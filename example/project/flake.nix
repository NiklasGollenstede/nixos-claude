{ description = (
    "A minimal example showing how to use blinders with Claude Code for a project."
); inputs = {

    nixpkgs = { url = "github:NixOS/nixpkgs/nixos-26.05"; };
    functions = { url = "github:NiklasGollenstede/nix-functions"; inputs.nixpkgs.follows = "nixpkgs"; };
    installer = { url = "github:NiklasGollenstede/nixos-installer"; inputs.nixpkgs.follows = "nixpkgs"; inputs.functions.follows = "functions"; };
    wiplib = { url = "github:NiklasGollenstede/nix-wiplib"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; };
    blinders = { url = "github:NiklasGollenstede/blinders/main"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; inputs.wiplib.follows = "wiplib"; };
    nixos-claude = { url = "github:NiklasGollenstede/nixos-claude"; inputs.nixpkgs.follows = "nixpkgs"; inputs.installer.follows = "installer"; inputs.functions.follows = "functions"; inputs.wiplib.follows = "wiplib"; inputs.blinders.follows = "blinders"; };
    systems.url = "github:nix-systems/default-linux";
    # (There is a bit of an chicken-and-egg problem with lockfiles of templates inside the repo that they should include. Any committed lockfile will necessarily be at least one commit behind (and even for that would need to be updated on every commit). That is the only reason why this template does not include a lock file -- do commit yours!)

}; outputs = inputs: inputs.functions.lib.importRepo inputs ./. (repo: [
    repo # automatic exports

    ## Export your repo's things:
    { overlays.default = (final: prev: { # export packages for consumption in flakes (/nix code) via overlays
        my-dev-shell = final.mkShell { packages = [ final.hello ]; };
    }); }
    { devShells = inputs.functions.lib.exportFromPkgs { inherit inputs; what = pkgs: {
        default = pkgs.my-dev-shell; # export your shell as "default" shell environment for easier use on the CLI
    }; }; }

    ## Enable `nix run .#init` to initialize a blinders sandbox (with Claude Code integration) matching this repo to be used rapidly from the CLI, editor integration, or Claude Code (in-workspace or via `./.blinders/bin/claude` in branch mode):
    (inputs.nixos-claude.lib.mkBlindersClaudeInitApp { # (takes the same arguments as blinders' »mkBlindersInitApp«)
        inherit inputs;
        # Allowing untrusted commands to modify a tree that is concurrently used by something/-one else is generally unsafe.
        # Disable for example the "Workspace Trust" in VSCode may help, but for example Claude Code currently has at least one bug that allows it system-wide read access if the workspace contains any writeable directories.
        # Consider the »--branch« option (or `./.blinders/bin/claude $branch`) if you want safe concurrent work.
        # (Also note that even with the shell sandboxed, the edit tools of AI agents still perform (untrusted) edits.)
        readOnlyCWD = true; # (the default) So even if somewhat inconvenient/limiting, one should generally use a read-only (or tmp-overlayed) tree for the sandbox.
        args = [ ]; # arguments always passed to the local blinders
        devShell = "my-dev-shell"; # A package/devShell in pkgs (see above)
        config = { pkgs, ... }: {
            environment.systemPackages = [ pkgs.hello ];
            programs.bash.interactiveShellInit = inputs.nixpkgs.lib.mkAfter ''
                export PS1="(blinders) $PS1"
            '';
            #programs.vscode.enable = true; # for shell integration
        };
        appName = "init"; # (Default) export the app as "init", so it can be run via »nix run .#init -- ...«
        addOutputs = true; # (Default) add all packages from this flake's overlays to the blinders profile, so they're available in the sandbox without needing to explicitly add them to the config
    })

]); }
