/*
# A single-host Claude environment (VM)

One host that runs all sessions itself (as `deprecated.nix` does on real hardware), as a VM (see `../modules/profiles/vm.nix`): `nix run .#single -- run-qemu`, or `PERSIST_DIR=/tmp/single-state $( nix build --print-out-paths .#nixosConfigurations.single.config.system.build.vm )/bin/run-single-vm`.
Its orchestrator only starts with an environment key (see below); without one, test sessions can be driven like the runner does (agents: `.claude-md/scripts/claude-remote-env-drive.py` in the libs repo).

*/
dirname: inputs: { config, pkgs, lib, name, modulesPath, ... }: { preface = {
    instances = [ "single" ];

}; imports = [ "${modulesPath}/virtualisation/qemu-vm.nix" ({ ## Claude Environment

    my.profiles.base.enable = true;
    services.claude-remote-env.enable = true;
    # On claude.ai/admin-settings/cloud-environments, enable "Allow self-hosted environments", and under "Self-hosted environments" click "+new", copy its key, and save it with `nix run .#secrets -- --edit claude/environment@single`. The orchestrator starts once it exists.
    services.claude-remote-env.secretFile = config.age.secrets."claude/environment@${name}".path or "/run/missing-secret";
    wip.services.secrets.include = [ "claude/environment@${name}" ]; # (regexes of) secrets that this host needs access to


}) ({ ## VM

    my.profiles.vm.enable = true;
    virtualisation.forwardPorts = [ { from = "host"; host.port = 2222; guest.port = 22; } ];


}) ]; }
