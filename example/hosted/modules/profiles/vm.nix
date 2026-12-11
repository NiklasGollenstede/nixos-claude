# For the hosts that only exist as VMs (`single`, `cluster`): the config is a VM (`config.system.build.vm`, or `nix run .#<name> -- run-qemu`), without disk.
# Everything but the environment's state (the host's `$PERSIST_DIR`) is gone after a reboot. The VM decrypts its root key (also its SSH host key) at start (with the dummy admin key, see `../../flake.nix`), and gets it as a systemd credential (see `wip.services.secrets`).
# Logins via SSH (as root, or the user) with the dummy key, which is fine only because the VMs are local. Agents: `.claude-md/scripts/{hosted,cluster}-vmd.sh` in the libs repo.
dirname: inputs: { config, options, pkgs, lib, ... }: let
    cfg = config.my.profiles.vm;
    dummyPub = lib.fileContents "${inputs.self}/secrets/ssh/dummy/ssh-dummy-key.pub";
    mac = "52:54:00:99:00:${lib.fixedWidthString 2 "0" (lib.toHexString cfg.index)}";
in {

    options.my.profiles.vm = {
        enable = lib.mkEnableOption "running the host as a (diskless) VM. The host must also import `\${modulesPath}/virtualisation/qemu-vm.nix` (which can't be done here: much of the config checks whether that is imported to tell VMs apart)";
        index = lib.mkOption { description = ''
            The VM's number in a network of VMs (connected via the vde switch at `$VDE_SOCK`): its address there is `10.99.0.<index>`, and host port `2229 + <index>` forwards to its SSH. All of them share `/home` from the host's `$HOME_DIR`.
        ''; type = lib.types.nullOr (lib.types.ints.between 1 254); default = null; };
    };

    config = lib.optionalAttrs (options ? virtualisation.qemu) (lib.mkIf cfg.enable (lib.mkMerge [ ({

        virtualisation.memorySize = lib.mkDefault (if cfg.index == null then 4096 else 2048); virtualisation.cores = lib.mkDefault (if cfg.index == null then 4 else 2); # (less per VM when there are several)
        virtualisation.graphics = false;
        virtualisation.diskImage = null; virtualisation.exposeHostNixDaemon = true; # (the sessions use Nix; this builds in the host's store, as the user that started the VM)
        virtualisation.sharedDirectories.persist = { source = ''"''${PERSIST_DIR:?must be the host dir for the persistent state of the VM}"''; target = config.services.claude-remote-env.stateDir; }; # (default »securityModel = "mapped-xattr"«: keeps the guest's owners and modes)
        # (nixpkgs already shares `$SHARED_DIR` from the host at `/tmp/shared`, e.g. for the inference token for tests)
        # The runners' dirs (with the sessions' `/tmp`) on 9p break SQLite (e.g. `nix shell`) and reopening deleted files via `/proc/self/fd/` (the MCP servers' `mcp-lib.sh`). They needn't survive a reboot:
        virtualisation.fileSystems."${config.services.claude-remote-env.stateDir}/sessions" = { fsType = "tmpfs"; device = "tmpfs"; options = [ "mode=711" ]; };

        # `/etc` is read-only, so the root key is restored to here (and linked):
        environment.etc."ssh/ssh_host_ed25519_key".source = "/var/lib/ssh/ssh_host_ed25519_key";

        users.users.root.openssh.authorizedKeys.keys = [ dummyPub ];
        users.users.gollenst.openssh.authorizedKeys.keys = [ dummyPub ]; # (for »blinders-claude --host=gollenst@...«, and putting things into »~/workspaces/«)
        users.users.other = { isNormalUser = true; uid = 1001; subUidRanges = [ { startUid = 1001 * 65536; count = 65536; } ]; subGidRanges = [ { startGid = 1001 * 65536; count = 65536; } ]; }; # (a second local user, for tests)


    }) (lib.mkIf (cfg.index != null) { ## Network of VMs

        virtualisation.forwardPorts = [ { from = "host"; host.port = 2229 + cfg.index; guest.port = 22; } ];
        virtualisation.qemu.options = [ ''-netdev vde,id=vms,sock="''${VDE_SOCK:?must be the vde switch that connects the VMs}"'' "-device virtio-net-pci,netdev=vms,mac=${mac}" ];
        systemd.network.networks."05-vms" = { matchConfig.MACAddress = mac; address = [ "10.99.0.${toString cfg.index}/24" ]; };
        virtualisation.sharedDirectories.home = { source = ''"''${HOME_DIR:?must be the host dir shared as /home by the networked VMs}"''; target = "/home"; }; # (the same users on all VMs, instead of NFS)


    }) ])); # (»optionalAttrs«: the options don't exist without qemu-vm.nix, even in »mkIf false«)

}
