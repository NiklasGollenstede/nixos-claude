{ description = (
    "" # TODO!
    # This flake file defines the inputs (other than except some files/archives fetched by hardcoded hash) and exports all results produced by this repository.
    # It should always pass »nix flake check« and »nix flake show --allow-import-from-derivation«, which means inputs and outputs comply with the flake convention.
); inputs = {

    # To update »./flake.lock«: $ nix flake update
    nixpkgs = { url = "github:NixOS/nixpkgs/nixos-26.05"; };
    functions = { url = "github:NiklasGollenstede/nix-functions"; inputs.nixpkgs.follows = "nixpkgs"; };
    installer = { url = "github:NiklasGollenstede/nixos-installer"; inputs.nixpkgs.follows = "nixpkgs"; inputs.functions.follows = "functions"; };
    wiplib = { url = "github:NiklasGollenstede/nix-wiplib"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; };
    blinders = { url = "github:NiklasGollenstede/blinders/main"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; inputs.wiplib.follows = "wiplib"; };
    systems.url = "github:nix-systems/default-linux";

}; outputs = inputs: inputs.functions.lib.importRepo inputs ./. (repo': let
    repo = repo'.override { defaultPackage = "blinders-claude"; };
    lib = repo.lib.__internal__;
in [ # Run »nix flake show« to see what this merges to:

    repo # lib.* nixosModules.* overlays.* (legacy)packages.*.* patches.*
    { templates.default = {
        path = builtins.path { path = "${inputs.self}/example"; name = "blinders-claude-template"; filter = path: type: baseNameOf path == "flake.nix"; };
        description = "Integrating blinders with Claude Code into a Nix Flake project"; };
    }
    (lib.claude.mkBlindersClaudeInitApp {
        inherit inputs; appName = "blinders-init";
        args = [ "--read-only=." ];
        config = { programs.vscode.enable = true; };
        argsFromFile = true; addOutputs = false;
    })
    (lib.inst.mkSystemsFlake { inherit inputs; hosts.files = [ "${inputs.self}/example/host.nix" ]; })

    # See ./example/flake.nix for a full example of mkBlindersClaudeInitApp.
    # See ./example/host.nix for a full example of »programs.claude« in a system config.

]); }
