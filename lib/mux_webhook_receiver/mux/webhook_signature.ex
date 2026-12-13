defmodule MuxWebhookReceiver.Mux.WebhookSignature do
  @moduledoc """
  Verifies the `Mux-Signature` header sent with every Mux webhook.

  Per https://www.mux.com/docs/core/verify-webhook-signatures the header looks like

      Mux-Signature: t=1565220904,v1=20c75c1180c701ee8a796e81507cfd5c932fc17cf63a4a55566fd38da3a2d3d2

  where `t` is a Unix timestamp and `v1` is the lowercase hex HMAC-SHA256 of
  `"<t>.<raw request body>"`, keyed with the endpoint's signing secret.

  Verification must use the **raw** request body exactly as received:
  re-encoding parsed JSON would change whitespace/key order and break the HMAC.

  This module is pure (no config, no clock unless defaulted) so it is easy to
  test; `MuxWebhookReceiverWeb.Plugs.VerifyMuxSignature` wires it into HTTP.
  """

  @scheme "v1"

  @type error_reason ::
          :missing_secret
          | :missing_signature
          | :malformed_signature
          | :invalid_signature
          | :stale_timestamp

  @doc """
  Verifies `header` against `raw_body` and `secret`.

  Options:

    * `:tolerance` - max allowed difference, in seconds, between the signed
      timestamp and now (default 300, matching Mux's SDKs). Applies in both
      directions so far-future timestamps are rejected too.
    * `:now` - current Unix time in seconds (for tests).
  """
  @spec verify(binary(), binary() | nil, binary() | nil, keyword()) ::
          :ok | {:error, error_reason}
  def verify(raw_body, header, secret, opts \\ [])

  def verify(_raw_body, _header, secret, _opts) when secret in [nil, ""],
    do: {:error, :missing_secret}

  def verify(_raw_body, header, _secret, _opts) when header in [nil, ""],
    do: {:error, :missing_signature}

  def verify(raw_body, header, secret, opts) when is_binary(raw_body) do
    tolerance = Keyword.get(opts, :tolerance, 300)
    now = Keyword.get_lazy(opts, :now, fn -> System.os_time(:second) end)

    with {:ok, timestamp, signatures} <- parse_header(header),
         :ok <- check_signature(raw_body, timestamp, signatures, secret) do
      check_timestamp(timestamp, now, tolerance)
    end
  end

  @doc """
  Computes the `Mux-Signature` header value for `raw_body` at `timestamp`.

  Used by the test suite (and handy for sending signed requests by hand).
  """
  @spec sign(binary(), binary(), integer()) :: binary()
  def sign(raw_body, secret, timestamp) do
    "t=#{timestamp},#{@scheme}=#{compute(raw_body, Integer.to_string(timestamp), secret)}"
  end

  # The documented format is "t=<ts>,v1=<sig>". We tolerate extra
  # comma-separated elements (e.g. future schemes) and accept any of
  # several v1 signatures, but require exactly one valid timestamp.
  defp parse_header(header) do
    pairs =
      header
      |> String.split(",")
      |> Enum.map(&String.split(String.trim(&1), "=", parts: 2))

    timestamps = for [k, v] <- pairs, k == "t", do: v
    signatures = for [k, v] <- pairs, k == @scheme, v != "", do: v

    with [timestamp] <- timestamps,
         {int, ""} <- Integer.parse(timestamp),
         [_ | _] <- signatures do
      {:ok, {timestamp, int}, signatures}
    else
      _ -> {:error, :malformed_signature}
    end
  end

  defp check_signature(raw_body, {timestamp, _int}, signatures, secret) do
    expected = compute(raw_body, timestamp, secret)

    # Constant-time comparison so an attacker cannot learn the signature
    # byte-by-byte from response timings.
    if Enum.any?(signatures, &Plug.Crypto.secure_compare(&1, expected)) do
      :ok
    else
      {:error, :invalid_signature}
    end
  end

  # Checked after the signature, as the docs recommend: the timestamp is only
  # trustworthy once we know it was signed by Mux.
  defp check_timestamp({_timestamp, int}, now, tolerance) do
    if abs(now - int) <= tolerance, do: :ok, else: {:error, :stale_timestamp}
  end

  defp compute(raw_body, timestamp, secret) do
    :crypto.mac(:hmac, :sha256, secret, [timestamp, ".", raw_body])
    |> Base.encode16(case: :lower)
  end
end
