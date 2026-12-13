defmodule MuxWebhookReceiver.Workers.ProcessWebhookEvent do
  @moduledoc """
  Processes one stored webhook event.

  Failures are retried by Oban with exponential backoff. The event row
  records the latest error and is marked `:failed` once retries run out, so
  problems are visible on the dashboard rather than only in logs.
  """

  use Oban.Worker, queue: :webhooks, max_attempts: 10

  require Logger

  alias MuxWebhookReceiver.Webhooks
  alias MuxWebhookReceiver.Webhooks.{Event, Handler}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"event_id" => event_id}} = job) do
    case Webhooks.get_event(event_id) do
      nil ->
        {:cancel, :event_not_found}

      # A job can run again after the event was handled (e.g. the node died
      # before Oban recorded success). Nothing to do.
      %Event{status: status} when status in [:processed, :skipped] ->
        :ok

      event ->
        process(event, job)
    end
  end

  defp process(event, job) do
    case safely_handle(event) do
      {:ok, status} ->
        {:ok, _event} = Webhooks.update_status(event, status)
        :ok

      {:error, reason} ->
        final_attempt? = job.attempt >= job.max_attempts
        status = if final_attempt?, do: :failed, else: :pending

        Logger.warning(
          "Processing Mux event #{event.mux_event_id} failed " <>
            "(attempt #{job.attempt}/#{job.max_attempts}): #{inspect(reason)}"
        )

        {:ok, _event} = Webhooks.update_status(event, status, format_error(reason))
        {:error, reason}
    end
  end

  # Convert exceptions into errors so the failure is recorded on the event
  # before Oban schedules the retry.
  defp safely_handle(event) do
    Handler.handle(event)
  rescue
    exception ->
      Logger.error(Exception.format(:error, exception, __STACKTRACE__))
      {:error, exception}
  end

  defp format_error(%Ecto.Changeset{errors: errors}), do: "invalid data: #{inspect(errors)}"
  defp format_error(exception) when is_exception(exception), do: Exception.message(exception)
  defp format_error(reason), do: inspect(reason)
end
