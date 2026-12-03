defmodule DealAgentWeb.FulfillmentUI do
  use Phoenix.Component

  attr :status, :string, required: true

  def status_badge(assigns) do
    ~H"""
    <span class="service-status" data-status={@status}>
      <span aria-hidden="true" class="service-status-dot"></span>
      {DealAgentWeb.OrderLive.status_label(@status)}
    </span>
    """
  end

  attr :status, :string, required: true

  def order_progress(assigns) do
    steps = [
      "awaiting_rider",
      "assigned",
      "shopping",
      "at_counter",
      "out_for_delivery",
      "delivered"
    ]

    assigns =
      assign(assigns, steps: steps, current: Enum.find_index(steps, &(&1 == assigns.status)))

    ~H"""
    <ol :if={@status != "cancelled"} class="service-progress" aria-label="Order progress">
      <li
        :for={{step, index} <- Enum.with_index(@steps)}
        data-complete={if not is_nil(@current) and index <= @current, do: "true", else: "false"}
        aria-current={if step == @status, do: "step"}
      >
        <span aria-hidden="true">{index + 1}</span>
        <span>{DealAgentWeb.OrderLive.status_label(step)}</span>
      </li>
    </ol>
    """
  end
end
