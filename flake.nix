{ description = ''
    Sandboxed Claude Code for NixOS: installs and configures Claude Code for safe work with local workspaces or claude.ai remote environments, using [blinders](https://github.com/NiklasGollenstede/blinders), a sandboxing tool for untrusted code/agents with Nix(OS).
''; inputs = {

    nixpkgs = { url = "github:NixOS/nixpkgs/nixos-26.05"; };
    functions = { url = "github:NiklasGollenstede/nix-functions"; inputs.nixpkgs.follows = "nixpkgs"; };
    installer = { url = "github:NiklasGollenstede/nixos-installer"; inputs.nixpkgs.follows = "nixpkgs"; inputs.functions.follows = "functions"; };
    wiplib = { url = "github:NiklasGollenstede/nix-wiplib"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; };
    blinders = { url = "github:NiklasGollenstede/blinders/main"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; inputs.wiplib.follows = "wiplib"; };
    systems.url = "github:nix-systems/default-linux";

}; outputs = inputs: let patches = {
    nixpkgs = [
        inputs.wiplib.patches.nixpkgs.mkApply-25-11 # (adds »lib.mkApply«)
    ];
}; in inputs.functions.lib.patchFlakeInputsAndImportRepo inputs patches ./. (inputs: repo': let
    repo = repo'.override { defaultPackage = "blinders-claude"; };
    lib = repo.lib.__internal__;
in [ # Run »nix flake show« to see what this merges to:

    # See ./example/project/flake.nix for a full example of mkBlindersClaudeInitApp.
    # See ./example/hosted/hosts/local.nix for a full example of »programs.claude« in a system config, and the rest of ./example/hosted/ for the self-hosted Claude environment (»services.claude-remote-env«).

    repo # lib.* nixosModules.* overlays.* (legacy)packages.*.* patches.*
    { templates.default = {
        path = builtins.path { path = "${inputs.self}/example/project"; name = "blinders-claude-template"; filter = path: type: baseNameOf path == "flake.nix"; };
        description = "Integrating blinders with Claude Code into a Nix Flake project"; };
    }
    (lib.claude.mkBlindersClaudeInitApp {
        inherit inputs; appName = "blinders-init";
        config = { programs.vscode.enable = true; };
        argsFromFile = true; addOutputs = false;
    })

]); }
