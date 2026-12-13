defmodule MuxWebhookReceiverWeb.Plugs.CacheRawBody do
  @moduledoc """
  A `Plug.Parsers` body reader that keeps a copy of the raw request body.

  `Plug.Parsers` consumes the body while decoding JSON, but webhook signature
  verification needs the exact bytes that were signed. Configured in the
  endpoint as:

      plug Plug.Parsers, body_reader: {MuxWebhookReceiverWeb.Plugs.CacheRawBody, :read_body, []}

  Only paths listed in `@cached_paths` are cached, so ordinary requests do not
  pay the memory cost of holding a second copy of their body.
  """

  @cached_paths [["webhooks", "mux"]]

  @doc "Reads the body and, for webhook paths, stores it in `conn.private[:raw_body]`."
  @spec read_body(Plug.Conn.t(), keyword()) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(%Plug.Conn{path_info: path_info} = conn, opts)
      when path_info in @cached_paths do
    case Plug.Conn.read_body(conn, opts) do
      {status, chunk, conn} when status in [:ok, :more] ->
        # The body may arrive in several chunks; accumulate them all.
        previous = conn.private[:raw_body] || ""
        {status, chunk, Plug.Conn.put_private(conn, :raw_body, previous <> chunk)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)

  @doc """
  Returns the cached raw body, or reads it now if `Plug.Parsers` skipped it
  (e.g. the request was not sent as `application/json`).
  """
  @spec fetch_raw_body(Plug.Conn.t()) :: {:ok, binary(), Plug.Conn.t()} | {:error, term()}
  def fetch_raw_body(%Plug.Conn{private: %{raw_body: body}} = conn), do: {:ok, body, conn}

  def fetch_raw_body(conn) do
    case Plug.Conn.read_body(conn) do
      {:ok, body, conn} -> {:ok, body, Plug.Conn.put_private(conn, :raw_body, body)}
      {:more, _partial, _conn} -> {:error, :too_large}
      {:error, reason} -> {:error, reason}
    end
  end
end
