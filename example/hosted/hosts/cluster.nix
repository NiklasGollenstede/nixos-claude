/*
# A cluster Claude environment (VMs)

A master and two runners (see `services.claude-remote-env.cluster`): the master receives all sessions, runs those without a selected workspace itself, and forwards the others to their workspace's runner. All hosts have the same users, and share the homes.
As VMs (see `../modules/profiles/vm.nix`, agents: `.claude-md/scripts/cluster-vmd.sh` and `cluster-test.sh` in the libs repo): a second network between them (the vde switch at `$VDE_SOCK`), and `/home` shared from the host's `$HOME_DIR` (instead of NFS). Work orders aren't verified (there is no orchestrator without an environment key, so the tests hand them to the spawn hook directly).

The master's SSH key for the runners is the secret `claude/cluster-key@master` (`nix run .#secrets -- --genkey-ssh claude/cluster-key@master`); the runners know it by its public key, and the master knows them by their host keys.

*/
dirname: inputs: { config, pkgs, lib, name, modulesPath, ... }: let
    pubKey = path: let file = "${inputs.self}/secrets/${path}.pub"; in if builtins.pathExists file then lib.fileContents file else null; # (null before the key was generated)
    instances = {
        "master" = 1; # polls for orders, runs pre-workspace sessions, designates and delegates to runners
        "runner1" = 2; # receive and run the actual workspace sessions
        "runner2" = 3; # receive and run the actual workspace sessions
    };
    isMaster = name == "master"; isRunner = !isMaster;
in { preface = {
    instances = builtins.attrNames instances; # (»lib« is »null« while the preface is evaluated)

}; imports = [ ({ ## Cluster

    # Description of the cluster for all participating hosts:
    services.claude-remote-env.cluster = {
        master = "master";
        runners = { runner1 = { }; runner2 = { }; };
    };


}) (lib.mkIf isMaster { ## Master

    my.profiles.base.enable = true;
    services.claude-remote-env.enable = true;
    # On claude.ai/admin-settings/cloud-environments, enable "Allow self-hosted environments", and under "Self-hosted environments" click "+new", copy its key, and save it with `nix run .#secrets -- --edit claude/environment@master`. The orchestrator starts once it exists.
    services.claude-remote-env.secretFile = config.age.secrets."claude/environment@${name}".path or "/run/missing-secret";
    services.claude-remote-env.cluster = {
        sshKeyFile = config.age.secrets."claude/cluster-key@master".path or "/run/missing-secret"; # to hand work orders to the runners ...
        runners = lib.genAttrs [ "runner1" "runner2" ] (runner: { hostKey = pubKey "ssh/host/host@${runner}"; }); # ... which it knows by their host keys
    };
    wip.services.secrets.include = [ "claude/.*@${name}" ]; # (regexes of) secrets that this host needs access to
    networking.hosts = lib.mapAttrs' (host: index: lib.nameValuePair "10.99.0.${toString index}" [ host ]) instances; # (the runners' `address`es)


}) (lib.mkIf isRunner { ## Runners

    my.profiles.base.enable = true;
    services.claude-remote-env.enable = true;
    services.claude-remote-env.cluster.masterKey = pubKey "claude/cluster-key@master"; # (only) the master may hand this runner work orders


}) (
    "${modulesPath}/virtualisation/qemu-vm.nix"
) ({ ## VMs

    my.profiles.vm = { enable = true; index = instances.${name}; };


}) ({ ## Unverified Work Orders

    # (The tests hand fake work orders to the master's spawn hook directly, see above.)
    services.claude-remote-env.decodeOrderCommand = toString (pkgs.writeShellScript "decode-unverified" ''
        p=''${1#*.} ; p=''${p%%.*} ; p=$( printf %s "$p" | ${pkgs.coreutils}/bin/tr '_-' '/+' ) ; while (( ''${#p} % 4 )) ; do p+== ; done ; printf %s "$p" | ${pkgs.coreutils}/bin/base64 -d
    '');


}) ]; }
