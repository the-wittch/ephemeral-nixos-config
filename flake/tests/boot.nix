{ config, ... }:
let
  nixos = config.ephemeral.aspects.nixos;
  hostApps = import ./_host-apps.nix { inherit config; };
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks.boot = pkgs.testers.runNixOSTest {
        name = "boot";
        # it usually takes 2.5 minutes
        globalTimeout = 600;

        # the unfree allowlist sets nixpkgs.config
        node.pkgsReadOnly = false;

        nodes.machine =
          { lib, pkgs, ... }:
          {
            imports = [
              nixos.vm
              nixos.pc
              nixos.full
              nixos.opensnitch
              nixos.gnome
              nixos.controld
              nixos.laptop
              nixos.fingerprint
              nixos.tailscale
              # a GNOME machine with no apps.json
              (hostApps "gnome-full")
            ];

            ephemeral.settings = {
              hostname = "boottest";
              username = "alice";
              diskDevice = "/dev/vda";
              swapSize = "1G";
              timeZone = "UTC";
              desktop = "gnome";
              useControlD = true;
            };

            boot.consoleLogLevel = lib.mkForce 7;
            environment.systemPackages = [
              pkgs.cryptsetup
              pkgs.e2fsprogs
              pkgs.file
            ];

            virtualisation.emptyDiskImages = [
              {
                size = 64;
                driveConfig.deviceExtraOpts.serial = "usb";
              }
            ];

            # for the copy of newly kept paths at boot; "root is wiped, /persist is kept" uses them
            preservation.preserveAt."/persist" = {
              directories = [
                {
                  directory = "/var/lib/carry-test";
                  user = "alice";
                  group = "users";
                  mode = "0750";
                }
                "/var/lib/carry-taken"
              ];
              files = [ "/var/lib/carry-test.conf" ];
            };
          };

        testScript =
          { nodes, ... }:
          let
            persisted = nodes.machine.preservation.preserveAt."/persist";
          in
          ''
            import json
            from datetime import timedelta

            kept_dirs = json.loads('${builtins.toJSON (map (d: d.directory) persisted.directories)}')
            # the credential key is mounted by persist.nix's own service, not by preservation
            kept_files = json.loads('${
              builtins.toJSON (map (f: f.file) persisted.files)
            }') + ["/var/lib/systemd/credential.secret"]

            def boot_is_clean(boot):
                machine.wait_for_unit("multi-user.target")
                machine.wait_until_succeeds("systemctl is-system-running --wait | grep -qxE 'running|degraded'", timeout=timedelta(seconds=180))

                cycles = machine.succeed("journalctl -b --no-pager -o cat | grep -i 'ordering cycle' || true").strip()
                assert cycles == "", f"boot {boot}: ordering cycle\n{cycles}"

                assert machine.succeed("stat -c %a /etc").strip() == "755", f"boot {boot}: /etc is not 755"

                failed = machine.succeed("systemctl --failed --no-legend --plain").strip()
                assert failed == "", f"boot {boot}: failed units\n{failed}"

                for unit in ["nix-daemon.socket", "systemd-resolved.service", "controld-resolver.service",
                             "flatpak-flathub.service", "home-manager-alice.service",
                             "display-manager.service",
                             "snapper-persist-setup.service", "snapper-timeline.timer"]:
                    machine.succeed(f"systemctl is-active --quiet {unit}")
                print(f"ok: boot {boot} is clean")

            def reboot():
                machine.shutdown()
                machine.start()

            with subtest("first boot, nothing on /persist yet"):
                machine.wait_for_unit("multi-user.target")
                machine.succeed("test -s /persist/var/lib/systemd/credential.secret")
                machine.succeed("test ! -L /var/lib/systemd/credential.secret && findmnt -n /var/lib/systemd/credential.secret")
                machine.succeed("echo boot-one-secret | systemd-creds encrypt --with-key=host --name=t - /persist/t.cred")
                machine.succeed("install -d /persist/etc && chmod 700 /persist/etc && printf 'testid\\n' > /persist/etc/controld-resolver")
                machine.succeed("install -d -m 755 /persist/passwords && install -m 644 /dev/null /persist/passwords/nobody")
                reboot()

            with subtest("second boot"):
                boot_is_clean(2)

            with subtest("secrets on /persist are root-only after a boot, however they were written"):
                assert machine.succeed("stat -c '%a %U' /persist/etc/controld-resolver /persist/passwords/nobody").split() == ["600", "root", "600", "root"]
                assert machine.succeed("stat -c %a /persist/passwords /persist/etc/ssh").split() == ["700", "755"]

            with subtest("Control D config reaches resolved, readable only by resolved"):
                conf = "/run/systemd/resolved.conf.d/controld.conf"
                assert machine.succeed(f"stat -c '%a %U %G' {conf}").strip() == "640 root systemd-resolve"
                machine.succeed(f"grep -qF 'testid.dns.controld.com' {conf}")
                machine.succeed("resolvectl dns | grep -qF 'testid.dns.controld.com'")

            with subtest("credential key is bind-mounted from /persist"):
                machine.succeed("findmnt -n /var/lib/systemd/credential.secret")
                machine.succeed("test -s /persist/var/lib/systemd/credential.secret")
                machine.succeed("test ! -L /var/lib/systemd/credential.secret && findmnt -n /var/lib/systemd/credential.secret")

            with subtest("home manager writes ~/.zshrc, and the first shell has no zsh wizard"):
                machine.succeed("readlink /home/alice/.zshrc | grep -q home-manager-files")
                out = machine.succeed(
                    "timeout 20 runuser -u alice -- script -qec 'zsh -i -c true' /dev/null </dev/null 2>&1 || true"
                )
                assert "zsh-newuser-install" not in out, f"zsh wizard ran:\n{out}"
                assert "not found" not in out, f"~/.zshrc has errors:\n{out}"

            with subtest("ephemeral-help lists the commands"):
                out = machine.succeed("ephemeral-help")
                for cmd in ["ephemeral-update", "controld-setup", "smb-setup", "luks-header-backup"]:
                    assert cmd in out, f"{cmd} missing from ephemeral-help:\n{out}"

            with subtest("nh, tailscale and smartd"):
                machine.succeed("command -v nh")
                machine.succeed("systemctl is-active --quiet tailscaled.service")
                machine.succeed("findmnt -n /var/lib/tailscale")
                machine.succeed("systemctl is-active --quiet smartd.service || systemctl show -p Result smartd.service | grep -qx Result=success")

            with subtest("the snowflake is the default user picture, and a chosen one stays"):
                machine.succeed("file /persist/var/lib/AccountsService/icons/alice | grep -q 'PNG image data, 512 x 512'")
                machine.succeed("grep -qx Icon=/var/lib/AccountsService/icons/alice /var/lib/AccountsService/users/alice")
                modes = machine.succeed("stat -c %a /var/lib/AccountsService/icons/alice /var/lib/AccountsService/users/alice").split()
                assert modes == ["644", "600"], f"picture and entry modes are {modes}"
                machine.succeed("stat -c %A /var/lib/AccountsService/icons | grep -q 'r-x$'")
                machine.succeed("printf mine > /var/lib/AccountsService/icons/alice && systemctl restart ephemeral-avatar.service")
                assert machine.succeed("cat /var/lib/AccountsService/icons/alice") == "mine"

            with subtest("hardening is on"):
                assert machine.succeed("sysctl -n kernel.kptr_restrict").strip() == "2"
                assert machine.succeed("sysctl -n kernel.unprivileged_bpf_disabled").strip() == "1"
                machine.succeed("grep -qx 'blacklist sctp' /etc/modprobe.d/nixos.conf")
                machine.fail("grep -qw '^sctp' /proc/modules")
                machine.succeed("grep -qw iommu.strict=1 /proc/cmdline")
                machine.succeed("grep -qw init_on_free=1 /proc/cmdline")
                machine.fail("grep -qw debugfs /proc/filesystems")
                machine.succeed("resolvectl status | grep -q -- -LLMNR")
                machine.succeed("grep -qx wifi.cloned-mac-address=stable /etc/NetworkManager/NetworkManager.conf")

            with subtest("nix daemon is for wheel only"):
                machine.succeed("runuser -u alice -- nix store info")
                machine.succeed("useradd -m mallory")
                machine.fail("runuser -u mallory -- nix store info")

            with subtest("root is locked, and sudo is for wheel only"):
                assert machine.succeed("getent shadow root | cut -d: -f2").strip() == "!"
                machine.fail("runuser -u mallory -- sudo -n true")

            with subtest("the firewall refuses what it wasn't told to allow, over IPv4 and IPv6, and SSH is off"):
                for ipt in ["iptables", "ip6tables"]:
                    rules = machine.succeed(f"{ipt} -S nixos-fw").splitlines()
                    assert rules[-1] == "-A nixos-fw -j nixos-fw-log-refuse", f"{ipt} nixos-fw doesn't end in a refusal:\n" + "\n".join(rules)
                    # Podman's DNS for its containers, on its own bridge, as exposure-eval allows
                    podman_dns = "-A nixos-fw -i podman+ -p tcp -m tcp --dport 53 -j nixos-fw-accept"
                    opened = [r for r in rules if "-p tcp" in r and "nixos-fw-accept" in r and r != podman_dns]
                    assert opened == [], f"{ipt} accepts TCP ports:\n" + "\n".join(opened)
                machine.fail("systemctl is-active --quiet sshd.service")

            with subtest("nothing new listens on TCP beyond loopback"):
                import ipaddress
                # each one here is kept closed by the firewall, which the subtest above checks
                known = {"22000": "Syncthing's sync port"}
                exposed = []
                for line in machine.succeed("ss -Htln").splitlines():
                    host, port = line.split()[3].rsplit(":", 1)
                    host = host.strip("[]").split("%")[0]
                    if (host in ("*", "0.0.0.0", "::") or not ipaddress.ip_address(host).is_loopback) and port not in known:
                        exposed.append(line)
                assert exposed == [], "listening beyond loopback, and not in the known list:\n" + "\n".join(exposed)

            with subtest("DNS goes over TLS, with no plaintext fallback"):
                status = machine.succeed("resolvectl status")
                assert "+DNSOverTLS" in status, status
                assert "Fallback DNS" not in status, status

            with subtest("Syncthing's web page has a password, readable by alice alone"):
                machine.wait_for_unit("syncthing-init.service")
                assert machine.succeed("stat -c '%U %a' /persist/etc/syncthing/gui-password").strip() == "alice 600"
                made = machine.succeed("cat /persist/etc/syncthing/gui-password")
                assert len(made) == 24 and "\n" not in made, repr(made)
                gui = machine.succeed("sed -n '/<gui /,/<\\/gui>/p' /home/alice/.config/syncthing/config.xml")
                assert "<user>alice</user>" in gui, gui
                assert "<password>$2" in gui, gui
                # made once; a reboot or rebuild keeps it
                machine.succeed("systemctl restart syncthing-gui-password.service")
                assert machine.succeed("cat /persist/etc/syncthing/gui-password") == made

            with subtest("Flathub was added offline"):
                machine.succeed("flatpak remotes --system --columns=name | grep -qx flathub")

            with subtest("the GDM login screen is dark"):
                scheme = machine.succeed(
                    "HOME=/var/empty DCONF_PROFILE=gdm dconf read /org/gnome/desktop/interface/color-scheme"
                ).strip()
                assert scheme == "'prefer-dark'", f"gdm color-scheme is {scheme!r}"

            with subtest("the wallpaper is rendered and is the default for GNOME and GDM"):
                png = "/run/current-system/sw/share/backgrounds/ephemeral/wallpaper.png"
                uri = f"'file://{png}'"
                machine.succeed(f"file -L {png} | grep -q 'PNG image data, 3840 x 2160'")
                user = machine.succeed(
                    "runuser -l alice -c 'GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.background picture-uri'"
                ).strip()
                assert user == uri, f"GNOME default wallpaper is {user!r}"
                gdm = machine.succeed(
                    "HOME=/var/empty DCONF_PROFILE=gdm dconf read /org/gnome/desktop/background/picture-uri"
                ).strip()
                assert gdm == uri, f"GDM wallpaper is {gdm!r}"

            with subtest("stylix: the site's palette for gtk, catppuccin for the cursor; the boot splash is our own"):
                machine.succeed("grep -qi '#0e0d16' /home/alice/.config/gtk-4.0/gtk.css")
                machine.succeed("grep -qx 'Theme=ephemeral' /etc/plymouth/plymouthd.conf")
                machine.succeed("test -d /run/current-system/sw/share/icons/catppuccin-mocha-dark-cursors")

            with subtest("GNOME extensions: tray and caffeine on, extension manager in place of the extensions app"):
                ext = machine.succeed(
                    "runuser -l alice -c 'GSETTINGS_BACKEND=memory gsettings get org.gnome.shell enabled-extensions'"
                ).strip()
                assert "appindicatorsupport@rgcjonas.gmail.com" in ext, f"enabled-extensions is {ext!r}"
                assert "caffeine@patapon.info" in ext, f"enabled-extensions is {ext!r}"
                machine.fail("test -e /run/current-system/sw/share/applications/org.gnome.Extensions.desktop")
                machine.succeed("test -e /run/current-system/sw/share/applications/com.mattjakeman.ExtensionManager.desktop")
                machine.succeed("test -d /run/current-system/sw/share/gnome-shell/extensions/appindicatorsupport@rgcjonas.gmail.com")

            with subtest("snapshots of /persist undo a delete, and stay root-only"):
                machine.succeed("echo precious > /persist/home/alice/notes.txt && chown alice /persist/home/alice/notes.txt")
                machine.succeed("systemctl start snapper-timeline.service")
                # the timeline service returns before the snapshot exists
                machine.wait_until_succeeds("snapper -c persist --csvout list --columns number | tail -n 1 | grep -qvx 0", timeout=timedelta(seconds=30))
                n = machine.succeed("snapper -c persist --csvout list --columns number | tail -n 1").strip()
                assert n.isdigit() and n != "0", f"no snapshot taken: {n!r}"
                machine.succeed("rm /home/alice/notes.txt")
                machine.succeed(f"cp -a /persist/.snapshots/{n}/snapshot/home/alice/notes.txt /home/alice/")
                assert machine.succeed("cat /home/alice/notes.txt").strip() == "precious"
                assert machine.succeed("stat -c %a /persist/.snapshots").strip() == "750"
                # a subvolume's root is inode 256, so snapshots of /persist don't contain the earlier ones
                assert machine.succeed("stat -c %i /persist/.snapshots").strip() == "256"
                machine.fail("runuser -u alice -- ls /persist/.snapshots")
                machine.succeed(f"btrfs property get -ts /persist/.snapshots/{n}/snapshot ro | grep -qx 'ro=true'")
                # how many there are and when the newest is from, which the panel reads as alice
                machine.succeed("systemctl start snapshot-dates.service")
                dates = json.loads(machine.succeed("runuser -u alice -- cat /run/ephemeral-snapshots/snapshots.json"))
                assert dates["count"] >= 1 and dates["last"] > dates["booted"] > 0, f"snapshot dates: {dates}"

            with subtest("luks-header-backup and ephemeral-backup refuse the same disk and memory, then a header is written"):
                machine.succeed(
                    "truncate -s 64M /persist/fake-disk.img"
                    " && printf secret > /root/key"
                    " && cryptsetup luksFormat --batch-mode --pbkdf pbkdf2 --pbkdf-force-iterations 1000"
                    "    --key-file /root/key /persist/fake-disk.img"
                    " && cryptsetup open --key-file /root/key /persist/fake-disk.img cryptroot"
                )
                for cmd in ["luks-header-backup /tmp/header.img", "ephemeral-backup /tmp"]:
                    out = machine.fail(f"{cmd} 2>&1")
                    assert "in memory" in out, f"{cmd}: {out}"
                machine.succeed("mkfs.ext4 -q /dev/mapper/cryptroot && install -d /mnt/inside && mount /dev/mapper/cryptroot /mnt/inside")
                for cmd in ["luks-header-backup /mnt/inside/header.img", "ephemeral-backup /mnt/inside"]:
                    out = machine.fail(f"{cmd} 2>&1")
                    assert "on the encrypted disk itself" in out, f"{cmd}: {out}"
                machine.succeed("umount /mnt/inside")
                machine.succeed("install -d /mnt/usb && mkfs.ext4 -q /dev/disk/by-id/virtio-usb && mount /dev/disk/by-id/virtio-usb /mnt/usb")
                machine.succeed("luks-header-backup /mnt/usb/header.img")
                machine.succeed("cryptsetup isLuks /mnt/usb/header.img")
                assert machine.succeed("stat -c %a /mnt/usb/header.img").strip() == "600"
                machine.fail("luks-header-backup /mnt/usb/header.img")

            # a reinstall depends on this file, so it's restored here as docs/backup.md says
            with subtest("an ephemeral-backup file opens with its passphrase only, and restores what it saved"):
                # age asks on the terminal, twice when encrypting. What's typed before it asks goes to
                # the sudo calls before it, which pass the terminal on to what they run, so it waits
                machine.succeed("{ sleep 10; printf 'correct horse\\n'; sleep 2; printf 'correct horse\\n'; sleep 5; }"
                                " | timeout 60 script -qec 'ephemeral-backup /mnt/usb' /dev/null >&2")
                saved = machine.succeed("ls /mnt/usb/ephemeral-backup-*.tar.age").strip()
                # the age ephemeral-backup itself uses, from its PATH; the system may not have one
                age = machine.succeed("grep -o '/nix/store/[a-z0-9]*-age-[^/:]*/bin' \"$(command -v ephemeral-backup)\" | head -n 1").strip() + "/age"
                machine.fail(f"printf 'wrong\\n' | timeout 30 script -qec '{age} -d -o /tmp/wrong.tar {saved}' /dev/null")
                machine.fail("test -s /tmp/wrong.tar")
                machine.succeed(f"printf 'correct horse\\n' | timeout 30 script -qec '{age} -d -o /tmp/restored.tar {saved}' /dev/null >&2")
                files = machine.succeed("tar -tf /tmp/restored.tar | grep -v '/$'").split()
                assert files, "the backup saved nothing"
                machine.succeed("install -d /tmp/restore && tar -C /tmp/restore -xf /tmp/restored.tar")
                for f in files:
                    machine.succeed(f"cmp /tmp/restore/{f} /{f}")
                machine.succeed("rm -rf /tmp/restore /tmp/restored.tar /tmp/wrong.tar")
                machine.succeed("umount /mnt/usb && cryptsetup close cryptroot && rm /persist/fake-disk.img")

            with subtest("root is wiped, /persist is kept"):
                machine.succeed("touch /root-was-here /persist/persist-was-here")
                # a dot file, so services that read their folder skip it
                for d in kept_dirs:
                    machine.succeed(f"findmnt -n {d} >/dev/null && touch {d}/.kept-across-reboot")
                # As if they'd been kept since this boot: a rebuild leaves them empty on /persist and
                # not yet mounted, with what was written to them still on the root. The boot copies it
                # across before the wipe, unless /persist already has something there.
                machine.succeed(
                    "umount /var/lib/carry-test /var/lib/carry-test.conf /var/lib/carry-taken"
                    " && find /persist/var/lib/carry-test -mindepth 1 -delete"
                    " && truncate -s 0 /persist/var/lib/carry-test.conf"
                    " && touch /var/lib/carry-test/.kept-across-reboot /var/lib/carry-taken/.kept-across-reboot"
                    " && install -d -m 0700 -o alice -g users /var/lib/carry-test/sub"
                    " && echo carried | install -m 0640 -o alice -g users /dev/stdin /var/lib/carry-test/sub/data"
                    " && echo carried > /var/lib/carry-test.conf"
                    " && echo ours > /var/lib/carry-taken/ours"
                )
                machine.succeed("test \"$(readlink /etc/machine-id)\" = /persist/etc/machine-id")
                machine.succeed("findmnt -n /var/lib/systemd/credential.secret")
                ids = {f: machine.succeed(f"sha256sum {f}").split()[0] for f in kept_files}
                reboot()
                boot_is_clean(3)
                machine.fail("test -e /root-was-here")
                machine.succeed("test -e /persist/persist-was-here")
                for d in kept_dirs:
                    machine.succeed(f"findmnt -n {d} >/dev/null")
                    # NixOS rewrites it at every boot from users.users.*.linger, so a file in it doesn't last
                    if d != "/var/lib/systemd/linger":
                        machine.succeed(f"test -e {d}/.kept-across-reboot")
                for f, before in ids.items():
                    # systemd refreshes the seed at every boot
                    if f.endswith("random-seed"):
                        machine.succeed(f"test -s {f}")
                    else:
                        assert machine.succeed(f"sha256sum {f}").split()[0] == before, f"{f} changed across the reboot"
                machine.succeed("test \"$(cat /var/lib/carry-test/sub/data)\" = carried")
                machine.succeed("test \"$(stat -c '%U %G %a' /var/lib/carry-test/sub/data)\" = 'alice users 640'")
                machine.succeed("test \"$(stat -c '%U %a' /var/lib/carry-test/sub)\" = 'alice 700'")
                machine.succeed("test \"$(cat /var/lib/carry-test.conf)\" = carried")
                machine.fail("test -e /var/lib/carry-taken/ours")
                machine.succeed("journalctl -b -u rollback -o cat | grep -qF '/var/lib/carry-test is newly kept'")
                got = machine.succeed("systemd-creds decrypt --name=t /persist/t.cred -").strip()
                assert got == "boot-one-secret", f"credential from boot 1 no longer decrypts: {got!r}"

            # the same paths the reboot above just showed are kept, as the explorer and --json see them
            with subtest("ephemeral-doctor persistence agrees with what the reboot kept"):
                report = json.loads(machine.succeed(
                    "ephemeral-doctor persistence --json --path / --path /root-was-here --path /var/tmp "
                    + " ".join(f"--path {p}" for p in kept_dirs + kept_files)))
                at = {p["path"]: p for p in report["paths"]}
                for p in kept_dirs + kept_files:
                    assert at[p]["classification"] == "persistent" and at[p]["verified"], f"{p}: {at[p]}"
                assert at["/"]["classification"] == "mixed", at["/"]
                for p in ["/root-was-here", "/var/tmp"]:
                    assert at[p]["classification"] == "ephemeral" and at[p]["survives_reboot"] is False, at[p]
                assert report["as_root"] and report["summary"]["unverified"] == 0, report["summary"]
                children = json.loads(machine.succeed("ephemeral-doctor persistence --children /var/lib"))
                assert children["paths"][0]["path"] == "/var/lib" and len(children["paths"]) > 1, children
                # a healthy machine has nothing critical, and the command says so with its exit code
                machine.succeed("ephemeral-doctor persistence --audit >&2")
                # the whole output: grep -q stops reading early, and the doctor's next line then fails
                assert "set up now" in machine.succeed("ephemeral-doctor persistence")

            with subtest("ephemeral reaches the same commands, and passes their exit codes back"):
                assert "ephemeral persistence" in machine.succeed("ephemeral --help")
                exported = json.loads(machine.succeed("ephemeral persistence export /var/lib/nixos"))
                assert exported["paths"][0]["classification"] == "persistent", exported
                machine.succeed("ephemeral persistence audit >&2")
                assert "/home/" in machine.succeed("ephemeral doctor kept").splitlines()
                status, _ = machine.execute("ephemeral no-such-command")
                assert status == 2, f"an unknown command exited {status}"
          '';
      };
    };
}
