
with subtest("the Ephemeral app opens from the menu, shows this machine, and saves a pick"):
    import json

    flake = "/persist/etc/nixos"
    note = "/home/alice/it's a note"
    machine.succeed(
        f"mkdir -p {flake} /var/lib/example && cd {flake} && echo '{{}}' >flake.nix"
        f" && echo '{{\"username\": \"alice\", \"desktop\": \"{desktop}\"}}' >settings.json"
        " && echo '[]' >apps.json && chown -R alice: . && touch /etc/example.conf /var/lib/example/data"
        f" && runuser -u alice -- touch \"{note}\""
    )
    systems = "readlink /run/current-system /nix/var/nix/profiles/system || true"
    before = machine.succeed(systems)

    def states():
        apps = json.loads(machine.succeed(user("ephemeral apps list --json")))["apps"]
        return {app["id"]: app["state"] for app in apps}

    def running():
        """the app's own processes; what it opens in a terminal is another program"""
        return machine.execute("pgrep -u alice -f '[.]ephemeral-desktop-wrapped'")[1].split()

    def press(key, times=1):
        for _ in range(times):
            machine.send_key(key)
            machine.sleep(1)

    def see(text, name=None):
        machine.wait_for_text(text, timeout=timedelta(seconds=90))
        if name:
            machine.sleep(1)
            machine.screenshot(name)

    # one entry for it all, not the terminal's beside it
    entries = machine.succeed("ls /run/current-system/sw/share/applications | grep -i ephemeral").split()
    assert entries == ["io.github.the_wittch.Ephemeral.desktop"], f"menu entries: {entries}"

    # the firewall asks about programs that start at the first login, on top of everything
    machine.execute("pkill -f '[o]pensnitch-ui'")
    machine.sleep(10)
    # as often as it takes: on a slow machine the desktop may not take keys yet
    for _ in range(8):
        # past the tour, and out of a search that was cut short
        press("esc", 3)
        machine.send_key("alt-f2" if desktop == "plasma" else "meta_l")
        machine.sleep(3)
        machine.send_chars("Ephemeral")
        machine.sleep(5)
        machine.screenshot("app-menu")
        press("ret")
        machine.execute("timeout 20 sh -c \"until pgrep -u alice -f '[.]ephemeral-desktop-wrapped'; do sleep 1; done\"")
        if running():
            break
    see("Kept across reboots")
    see("limited checks", "app-system")
    machine.fail("pgrep -f 'ephemeral-doctor [l]ost'")

    press("ctrl-2")
    see("What the config keeps")
    machine.send_chars("/var/lib/example\n")
    see("Survives a reboot. No", "app-kept")

    press("ctrl-3")
    see("Look Now")
    press("ctrl-r")
    see("to look at", "app-wiped")

    press("ctrl-k")
    see("Pending")
    had = states()
    assert had["keepassxc"] == "available", f"before: {had}"
    machine.send_chars("keepassxc")
    # its row; the search has it in small letters
    see("KeePassXC", "app-apps")
    # over Refresh, the filters and Review
    press("tab", 4)
    press("ret")
    machine.wait_until_succeeds(f"grep -q keepassxc {flake}/apps.json", timeout=timedelta(seconds=60))
    see("Undo", "app-added")
    assert states() == {**had, "keepassxc": "add"}, f"added: {states()}"
    # the button is Undo now, and still has the focus
    press("ret")
    machine.wait_until_fails(f"grep -q keepassxc {flake}/apps.json", timeout=timedelta(seconds=60))
    assert states() == had, f"taken back: {states()}"

with subtest("a terminal gets the path as it was typed"):
    press("ctrl-1")
    press("ctrl-f")
    machine.send_chars(note + "\n")
    see("Bring it back")
    # from Cancel to the button above it
    press("shift-tab")
    press("ret")
    pid = machine.wait_until_succeeds("pgrep -u alice -f 'python.*ephemeral-desktop-run [r]estore'", timeout=timedelta(seconds=60)).split()[0]
    line = machine.succeed(f"tr '\\0' '\\n' </proc/{pid}/cmdline").split("\n")
    assert bytes.fromhex(line[-2][1:]).decode() == note, f"the terminal's program has {line}"
    machine.sleep(3)
    machine.screenshot("app-terminal")
    machine.execute("pkill -u alice -f 'ephemeral-desktop-run [r]estore'")
    machine.sleep(2)

with subtest("started again it's the same window, and closed it leaves nothing"):
    first = running()
    assert len(first) == 1, f"the app's processes: {first}"
    machine.succeed(user("systemd-run --user --wait --quiet /run/current-system/sw/bin/ephemeral-desktop --view=apps --search-apps=firefox"))
    see("LibreWolf", "app-again")
    assert running() == first, f"started again: {running()}, was {first}"
    print("memory, in KiB:", machine.succeed(f"ps -o rss= -p {first[0]}").strip())
    press("ctrl-w")
    machine.wait_until_fails("pgrep -u alice -f '[.]ephemeral-desktop-wrapped|[e]phemeral-doctor'", timeout=timedelta(seconds=30))
    assert states() == had
    assert before == machine.succeed(systems), "something rebuilt"
    said = machine.succeed(f"journalctl -b _UID={uid} -o cat | grep -E '^Traceback|ephemeral.*(CRITICAL|WARNING)|(Gtk|Adwaita|GLib).*CRITICAL' || true")
    print(f"warnings:\n{said}")
    assert "Traceback" not in said
    machine.succeed(f"rm -r {flake} /var/lib/example /etc/example.conf")
