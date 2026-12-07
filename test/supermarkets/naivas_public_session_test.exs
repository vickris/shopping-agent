defmodule DealAgent.Supermarkets.NaivasPublicSessionTest do
  use ExUnit.Case, async: false
  alias DealAgent.Supermarkets.Naivas.PublicSession

  setup do
    old = Application.get_env(:deal_agent, :naivas_public_session_script)

    Application.put_env(
      :deal_agent,
      :naivas_public_session_script,
      Path.expand("../support/naivas_catalogue_runtime.mjs", __DIR__)
    )

    on_exit(fn ->
      send(PublicSession, :timeout)
      :sys.get_state(PublicSession)

      if old,
        do: Application.put_env(:deal_agent, :naivas_public_session_script, old),
        else: Application.delete_env(:deal_agent, :naivas_public_session_script)
    end)

    :ok
  end

  test "public searches reuse a browser worker and idle expiry closes it" do
    assert %{"html" => first} = PublicSession.fetch("water")
    assert %{"html" => second} = PublicSession.fetch("eggs")
    assert hd(String.split(first, ":")) == hd(String.split(second, ":"))
    send(PublicSession, :timeout)
    assert %{"html" => restarted} = PublicSession.fetch("meat")
    refute hd(String.split(first, ":")) == hd(String.split(restarted, ":"))
  end

  test "cancelled callers release the worker before another search" do
    %{"html" => initial} = PublicSession.fetch("water")
    owner = spawn(fn -> PublicSession.fetch("hold") end)
    on_exit(fn -> Process.exit(owner, :kill) end)
    assert wait_for_monitor(owner)
    Process.exit(owner, :kill)
    assert %{"html" => restarted} = PublicSession.fetch("eggs")
    refute hd(String.split(initial, ":")) == hd(String.split(restarted, ":"))
  end

  defp wait_for_monitor(owner, attempts \\ 100)
  defp wait_for_monitor(_, 0), do: false

  defp wait_for_monitor(owner, attempts) do
    {:monitors, monitors} = Process.info(Process.whereis(PublicSession), :monitors)

    if {:process, owner} in monitors,
      do: true,
      else:
        (
          Process.sleep(10)
          wait_for_monitor(owner, attempts - 1)
        )
  end
end
