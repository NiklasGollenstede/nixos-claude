/*
# The current real `hosted` machine

A single self-hosted server that runs Claude Code sessions (started from claude.ai, in an environment of your team) each in its own blinders sandbox, as a local user that the session's Claude account maps to (see `../modules/profiles/base.nix`). Kept for as long as the machine runs under this name; `single.nix` is the same as a VM.

## Setup

1. Replace the users and the `accountCommand` (in `../modules/profiles/base.nix`) and `secrets/admin.pub` with your own. You may also want to create a new host key that you can decrypt (for the installation):
        nix run .'#'secrets -- --identity=<your key> --genkey-ssh ssh/host/host@hosted
2. Add the environment's key (see `single.nix`): `nix run .'#'secrets -- --identity=<your key> --edit claude/environment@hosted`
3. Set the disk size below, and install:
        nix run .'#'hosted -- install-system --disks=/dev/sda      # (also see `-- --help`)
    Then boot, and log in as root via SSH.
4. Check: `systemctl status claude-remote-env`, `journalctl -fu claude-remote-env`, then select the environment on claude.ai.

*/
dirname: inputs: { config, pkgs, lib, name, ... }: let
    sshKeys = lib.filter (line: line != "") (lib.splitString "\n" (builtins.readFile "${inputs.self}/secrets/admin.pub"));
in { preface = {
    instances = [ "hosted" ]; # TODO: remove once the machine is replaced

}; imports = [ ({ ## Claude Environment

    my.profiles.base.enable = true;
    services.claude-remote-env.enable = true;
    services.claude-remote-env.secretFile = config.age.secrets."claude/environment@${name}".path or "/run/missing-secret"; # (see `single.nix`)
    wip.services.secrets.include = [ "claude/environment@${name}" ]; # (regexes of) secrets that this host needs access to


}) ({ ## Hardware

    boot.loader.systemd-boot.enable = true; setup.bootpart.enable = true;
    boot.kernelParams = [ "console=tty0" ];

    setup.disks.devices.primary.size = "512110190592"; # 512 GiB
    setup.temproot.swap.size = "32G";
    setup.temproot.enable = true;
    setup.temproot.temp.type = "zfs";
    setup.temproot.local.type = "zfs";
    setup.temproot.remote.type = "none"; # no backups

    # `/` is cleared on every boot, so keep what must survive on its own (local) dataset:
    setup.temproot.local.mounts."/var/lib/claude-remote-env" = { mode = "711"; }; # orchestrator and session state
    setup.temproot.local.mounts."/home" = { mode = "755"; }; # the users' homes (with their workspaces)


}) ({ ## Access

    users.users.root.openssh.authorizedKeys.keys = sshKeys;
    users.users.gollenst.openssh.authorizedKeys.keys = sshKeys; # (for »blinders-claude --host=gollenst@hosted«, and putting things into »~/workspaces/«)
    services.getty.autologinUser = "root";
    boot.kernelParams = [ "rd.systemd.debug_shell" "systemd.debug_shell" ];


}) ]; }
