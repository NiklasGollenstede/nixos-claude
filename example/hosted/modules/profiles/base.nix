# The base config of the hosts in `../../hosts/` that run the Claude environment (all but `local.nix`): everything they need that isn't specific to the environment itself, plus the local users that sessions run as.
dirname: inputs: { config, pkgs, lib, name, ... }: let
    cfg = config.my.profiles.base;
in {

    options.my.profiles.base = {
        enable = lib.mkEnableOption "the base config of the hosts that run the Claude environment";
    };

    config = lib.mkIf cfg.enable (lib.mkMerge [ ({ ## System

        nixpkgs.hostPlatform = "x86_64-linux"; system.stateVersion = "26.05";

        wip.base.enable = true;
        documentation.enable = false;

        system.etc.overlay = { enable = true; mutable = false; };
        boot.initrd.systemd.enable = true; # (required for the overlay)
        wip.users.static = true; # (all users need fixed IDs ...)
        wip.users.autoIDs = true; # (... which this takes from `config.ids` where nixpkgs has them)
        users.groups.polkituser.gid = 28; # (polkit is used by `services.claude-remote-env`; nixpkgs sets only its UID, to 28)

        # Secrets: each host's root key (also its SSH host key) in `ssh/host/host@<name>`, and the host's `claude/*@<name>` secrets:
        wip.services.secrets.enable = true;
        wip.services.secrets.rootKeyEncrypted = "ssh/host/host@${name}"; # (backup of) the host's decryption key, for (re-)installations, and for VMs

        networking.useDHCP = false; networking.useNetworkd = true;
        systemd.network.networks."10-wired" = { matchConfig.Name = "en* eth*"; networkConfig.DHCP = "yes"; };
        services.resolved.enable = true; # (NixOS then links `/etc/resolv.conf` to resolved's stub in `/run`)

        services.openssh.enable = true;
        services.openssh.settings.PermitRootLogin = "prohibit-password";

        environment.systemPackages = [ pkgs.git pkgs.tmux pkgs.htop pkgs.tree pkgs.curl pkgs.rsync ]; # (»rsync« for »blinders-claude --host=...«)


    }) ({ ## Claude Code Version

        services.claude-remote-env.package = pkgs.claude-code.override { manifest = lib.importJSON (builtins.fetchurl {
            url = "https://downloads.claude.ai/claude-code-releases/2.1.332/manifest.json";
            sha256 = "sha256-Sx4H55NRedv8YEbohznJBYiXVyoumOJnndq+Y/83pXA=";
        }); };


    }) ({ ## Users

        # The local users (that sessions run as), and which Claude accounts map to them:
        services.claude-remote-env.accountCommand = pkgs.writeShellScript "claude-accounts" ''
            case $CLAUDE_REMOTE_ENV_ACCOUNT_EMAIL in
                gollenstede@ibr.cs.tu-bs.de) echo gollenst ;;
            esac
        '';
        users.users.gollenst = {
            isNormalUser = true; uid = 1000;
            subUidRanges = [ { startUid = 1000 * 65536; count = 65536; } ]; # (for blinders; explicit, because of the static users)
            subGidRanges = [ { startGid = 1000 * 65536; count = 65536; } ];
        };


    }) ]);

}
