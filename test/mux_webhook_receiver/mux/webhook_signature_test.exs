defmodule MuxWebhookReceiver.Mux.WebhookSignatureTest do
  use ExUnit.Case, async: true

  alias MuxWebhookReceiver.Mux.WebhookSignature

  @secret "whsec_test"
  @body ~s({"type":"video.asset.ready","id":"evt_1"})
  @now 1_765_627_200

  describe "verify/4" do
    test "accepts a correctly signed body" do
      header = WebhookSignature.sign(@body, @secret, @now)
      assert :ok = WebhookSignature.verify(@body, header, @secret, now: @now)
    end

    test "matches the format documented by Mux (hex HMAC-SHA256 of \"t.body\")" do
      expected =
        :crypto.mac(:hmac, :sha256, @secret, "#{@now}.#{@body}") |> Base.encode16(case: :lower)

      assert WebhookSignature.sign(@body, @secret, @now) == "t=#{@now},v1=#{expected}"
    end

    test "rejects a signature made with a different secret" do
      header = WebhookSignature.sign(@body, "wrong_secret", @now)

      assert {:error, :invalid_signature} =
               WebhookSignature.verify(@body, header, @secret, now: @now)
    end

    test "rejects a tampered body" do
      header = WebhookSignature.sign(@body, @secret, @now)
      tampered = String.replace(@body, "ready", "errored")

      assert {:error, :invalid_signature} =
               WebhookSignature.verify(tampered, header, @secret, now: @now)
    end

    test "rejects a re-signed timestamp (signature covers the timestamp)" do
      "t=" <> rest = WebhookSignature.sign(@body, @secret, @now - 3600)
      [_old_ts, sig] = String.split(rest, ",", parts: 2)

      assert {:error, :invalid_signature} =
               WebhookSignature.verify(@body, "t=#{@now},#{sig}", @secret, now: @now)
    end

    test "rejects timestamps outside the tolerance, in either direction" do
      old = WebhookSignature.sign(@body, @secret, @now - 301)
      future = WebhookSignature.sign(@body, @secret, @now + 301)

      assert {:error, :stale_timestamp} = WebhookSignature.verify(@body, old, @secret, now: @now)

      assert {:error, :stale_timestamp} =
               WebhookSignature.verify(@body, future, @secret, now: @now)
    end

    test "tolerance is configurable" do
      header = WebhookSignature.sign(@body, @secret, @now - 600)

      assert :ok = WebhookSignature.verify(@body, header, @secret, now: @now, tolerance: 900)

      assert {:error, :stale_timestamp} =
               WebhookSignature.verify(@body, header, @secret, now: @now, tolerance: 60)
    end

    test "accepts any matching v1 signature when several are present" do
      "t=" <> _ = valid = WebhookSignature.sign(@body, @secret, @now)
      header = "t=#{@now},v1=#{String.duplicate("0", 64)},#{List.last(String.split(valid, ","))}"

      assert :ok = WebhookSignature.verify(@body, header, @secret, now: @now)
    end

    test "rejects missing or malformed headers" do
      assert {:error, :missing_signature} = WebhookSignature.verify(@body, nil, @secret)
      assert {:error, :missing_signature} = WebhookSignature.verify(@body, "", @secret)

      for header <- ["garbage", "t=abc,v1=deadbeef", "v1=deadbeef", "t=#{@now}", "t=1,t=2,v1=x"] do
        assert {:error, :malformed_signature} =
                 WebhookSignature.verify(@body, header, @secret, now: @now),
               "expected #{inspect(header)} to be malformed"
      end
    end

    test "fails closed when no secret is configured" do
      header = WebhookSignature.sign(@body, "", @now)
      assert {:error, :missing_secret} = WebhookSignature.verify(@body, header, nil)
      assert {:error, :missing_secret} = WebhookSignature.verify(@body, header, "")
    end
  end
end
