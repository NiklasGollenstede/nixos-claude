dirname: inputs: { config, pkgs, lib, name, ... }: { preface.instances = [ "minimal" "custom" ]; imports = [ {
    # (This assumes `blinders` and `nixos-claude` inputs (overlays and modules) have been imported.)

} (if (name == "minimal") then { ## Minimal but safe setup

    programs.claude.enable = true;
    programs.claude.package = pkgs.claude-code;
    # And `nix run github:NiklasGollenstede/nixos-claude#blinders-init` to create (or update) a `./.blinders/` state directory before using `claude` in a workspace.


} else { ## Customized Setup

    programs.claude.enable = true;
    programs.claude.package = pkgs.callPackage "${inputs.nixpkgs-unstable or inputs.nixpkgs}/pkgs/by-name/cl/claude-code/package.nix" { };
    programs.claude.blinders.requireLocalState = false; # allow claude to run in workspaces without initialization (see above), but with some features disabled
    programs.claude.blinders.ssh.enable = true; # let the agent ask you to establish SSH connections in its sandbox, securely using your SSH config and authentication
    programs.claude.ponytail.enable = true; # enable the popular ponytail skillset (to be used explicitly, or ...)
    programs.claude.ponytail.asPlugin = true; # (default) ... enabled by default, plus its UI extensions
    programs.claude.settings.permissions.deny.Read."//**/.my-secrets" = true; # (example) deny (Read) tool access to files
    programs.claude.blinders.forShells.args = [ "--hide-glob=?**/.my-secrets" ]; # same also for the shell (Bash) tool (but the files/dirs have to exist when the call starts)
    programs.claude.instructions = "plz be smart"; # system-wide instructions, to describe your policies and preferences

    # Use Claude Code in the VSCode extension, with all settings applied:
    environment.systemPackages = lib.optionals (inputs?nix-vscode-extensions) [
        (pkgs.vscode-with-extensions.override { vscodeExtensions = [
            pkgs.nix-vscode-extensions.vscode-marketplace.anthropic.claude-code # patched if present
        ]; })
    ];

    programs.claude.allowInHome = true; # (NOT default) if you are feeling really lucky


}) { ## Bootable System

    nixpkgs.hostPlatform = "x86_64-linux";
    system.stateVersion = "26.05";
    boot.loader.extlinux.enable = true;
    setup.temproot.enable = true;
    setup.temproot.local.bind.base = "ext4";
    setup.temproot.remote.type = "none";

    nixpkgs.config.allowUnfree = true; # (claude-code is unfree)


} ]; }
