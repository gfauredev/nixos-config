{ lib, config, ... }:
let
  inherit (lib.generators) mkLuaInline;
  mkBindOpts = opts: key: action: description: {
    _args = [
      key
      (mkLuaInline action)
    ]
    ++ lib.optional (opts != { }) opts
    ++ [ { inherit description; } ];
  };
  mkExecBindOpts =
    opts: key: cmd: description:
    mkBindOpts opts key "hl.dsp.exec_cmd([=[${cmd}]=])" description;

  # Fall back to config.launch.app inside the single /bin/sh that Hyprland's exec dispatcher spawns
  withAppFallback =
    cmd:
    let
      bin = builtins.head (lib.splitString " " cmd);
    in
    if cmd == config.launch.app || lib.hasPrefix "/nix/store/" bin then
      cmd
    else
      "if command -v ${lib.escapeShellArg bin} >/dev/null 2>&1; then exec ${cmd}; else exec ${config.launch.app}; fi";
in
{
  inherit mkBindOpts mkExecBindOpts;
  mkBind = mkBindOpts { };
  mkExecBind = mkExecBindOpts { };

  genBinds =
    mod: workspaceSet:
    lib.concatLists (
      lib.mapAttrsToList (
        key: ws:
        let
          already = withAppFallback (ws.already or config.launch.app);
          empty = withAppFallback (ws.empty or config.launch.app);
          alreadyRule = lib.optionalString (ws ? alreadyRule) "; ${ws.alreadyRule}";
          emptyRule = lib.optionalString (ws ? emptyRule) "; ${ws.emptyRule}";
        in
        [
          (mkBindOpts { } "${mod} + ${key}" ''
            function()
              local active = hl.get_active_workspace()
              if active and active.name == "${ws.name}" then
                hl.dispatch(hl.dsp.exec_cmd([=[[workspace name:${ws.name}${alreadyRule}] ${already}]=]))
              else
                hl.dispatch(hl.dsp.focus({ workspace = "name:${ws.name}" }))
                local target = hl.get_workspace("name:${ws.name}")
                if not target or target.windows == 0 then
                  hl.dispatch(hl.dsp.exec_cmd([=[[workspace name:${ws.name}${emptyRule}] ${empty}]=]))
                end
              end
            end
          '' "Focus workspace ${ws.name}")
          (mkBindOpts { } "${mod} + SHIFT + ${key}" ''
            function()
              local active = hl.get_active_workspace()
              if active and active.name == "${ws.name}" then
                hl.dispatch(hl.dsp.workspace.move({ monitor = "+1" }))
              else
                hl.dispatch(hl.dsp.window.move({ workspace = "name:${ws.name}" }))
              end
            end
          '' "Move focused window to ${ws.name} workspace")
        ]
      ) workspaceSet
    );
}
