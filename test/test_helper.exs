Mox.defmock(MuxWebhookReceiver.Mux.ClientMock, for: MuxWebhookReceiver.Mux.Client)

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(MuxWebhookReceiver.Repo, :manual)
