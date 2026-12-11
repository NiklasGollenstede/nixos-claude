{ description = ''
    Example deployments of the self-hosted Claude Code environment (`services.claude-remote-env`, see `../../modules/services/claude-remote-env.nix`), and of `programs.claude` on a workstation:
    * `hosts/single.nix`: a single host that runs all sessions (as a VM),
    * `hosts/cluster.nix`: a master and two runners (as VMs),
    * `hosts/deprecated.nix`: the current real `hosted` machine (for as long as it runs under that name),
    * `hosts/local.nix`: `programs.claude` on a workstation (`minimal`, `custom`).
    Run a VM with: `nix run .#single -- run-qemu` (or build `.#nixosConfigurations.<name>.config.system.build.vm`).
''; inputs = {

    nixos-claude = { url = "path:../.."; }; # Adjust to `github:NiklasGollenstede/nixos-claude` when using this as a template.
    # Need to also have these as direct inputs (or import their modules and overlays explicitly):
    nixpkgs.follows = "nixos-claude/nixpkgs";
    functions.follows = "nixos-claude/functions";
    installer.follows = "nixos-claude/installer";
    wiplib.follows = "nixos-claude/wiplib";
    blinders.follows = "nixos-claude/blinders";
    systems.follows = "nixos-claude/systems";

}; outputs = inputs: let patches = {

    nixpkgs = [
        inputs.wiplib.patches.nixpkgs.mkApply-25-11 # (adds »lib.mkApply«)
        inputs.wiplib.patches.nixpkgs.nix-daemon-enable-26-05 # (adds »nix.daemon.enable«, for »virtualisation.exposeHostNixDaemon« in the VMs)
    ];

}; in inputs.functions.lib.patchFlakeInputsAndImportRepo inputs patches ./. (inputs: repo: [
    repo # lib.* (nothing else here)

    # The secrets (at least the hosts' root keys, see »wip.services.secrets.rootKeyEncrypted«), managed with »nix run .#secrets -- --help«.
    # The VM hosts' secrets are encrypted for the dummy admin key in this repo (which is therefore not a secret at all), so that their VMs can decrypt their root keys without any setup. Replace it with your own key(s) for real hosts:
    (inputs.wiplib.lib.mkSecretsApp { inherit inputs; adminPubKeys = {
        ${inputs.nixpkgs.lib.fileContents ./secrets/ssh/dummy/ssh-dummy-key.pub} =".*@(single|master|runner[0-9]+)";
    }; getPrivateKeyPath = pkgs: "echo ${./secrets/ssh/dummy/ssh-dummy-key}"; }) # apps.*.secrets

    # One NixOS configuration per host name in »instances« of the files in »./hosts/«, with the modules of all inputs:
    (inputs.installer.lib.mkSystemsFlake { inherit inputs; hosts.dir = ./hosts; }) # nixosConfigurations.* apps.*-linux.* packages.*-linux.all-systems

]); }
