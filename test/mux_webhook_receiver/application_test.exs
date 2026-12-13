defmodule MuxWebhookReceiver.ApplicationTest do
  # Changes the running endpoint's configuration, which every other test
  # shares. ExUnit runs synchronous modules only after all async ones have
  # finished, so no concurrent test can observe the temporary config.
  use ExUnit.Case, async: false

  alias MuxWebhookReceiverWeb.Endpoint

  setup do
    original = current_endpoint_config()

    on_exit(fn ->
      :ok = MuxWebhookReceiver.Application.config_change([{Endpoint, original}], [], [])
    end)

    %{original: original}
  end

  describe "config_change/3" do
    test "applies changed endpoint configuration to the running endpoint", %{original: original} do
      changed =
        List.keystore(
          original,
          :url,
          0,
          {:url, [scheme: "https", host: "example.test", port: 443]}
        )

      assert :ok = MuxWebhookReceiver.Application.config_change([{Endpoint, changed}], [], [])

      assert Endpoint.config(:url)[:host] == "example.test"
      # Cached values derived from the config (like the URL) are refreshed too.
      assert Endpoint.url() == "https://example.test"
    end

    test "leaves the endpoint config alone when only other config changed" do
      url_before = Endpoint.url()

      assert :ok =
               MuxWebhookReceiver.Application.config_change(
                 [{:some_other_key, [enabled: true]}],
                 [],
                 []
               )

      assert Endpoint.url() == url_before
    end
  end

  # `Endpoint.config_change/2` replaces the endpoint's whole configuration
  # (keys missing from the new config are deleted), so changes must start from
  # the complete current config. Phoenix keeps it in an ETS table named after
  # the endpoint; `:__config__` is the config server's own bookkeeping entry.
  defp current_endpoint_config do
    Endpoint
    |> :ets.tab2list()
    |> Enum.reject(fn {key, _value} -> key == :__config__ end)
  end
end
