dirname: inputs: { config, pkgs, lib, ... }: let lib = inputs.self.lib.__internal__; in let
    cfg = config.profiles.blinders.claude;
in {

    options = { profiles.blinders.claude = {
        enable = lib.mkEnableOption "the managed Claude Code configuration (in »/etc/claude-code/«) for agents running fully inside a blinders sandbox (i.e., in branch mode, see »blinders-claude«). This is enabled in the profiles created by »mkBlindersClaudeInitApp« and (with »programs.claude.enable«) in the system-wide blinders profile (»programs.blinders.system-profile«)";
    }; };

    config = lib.mkIf cfg.enable {

        profiles.blinders.ssh.enable = lib.mkDefault true;

        environment.etc."claude-code/managed-settings.json".source = (pkgs.formats.json { }).generate "claude-managed-settings.json" {
            permissions.defaultMode = "bypassPermissions"; # everything is sandboxed, and the results are reviewed outside
            skipDangerousModePermissionPrompt = true;
            attribution = { commit = ""; pr = ""; }; # no »Co-Authored-By« trailers: in branch mode, the agent is the commits' author (see »blinders-claude« and »blinders --author«)
            includeCoAuthoredBy = false; # (deprecated predecessor of the above)
        };
        environment.etc."claude-code/CLAUDE.md".source = ./blinders-branch-claude.md;
        environment.etc."claude-code/.claude/skills/rebase/SKILL.md".source = ./blinders-rebase-skill.md;

    };

}
