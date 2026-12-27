{ lib, config, ... }:
let
  inherit (lib.generators) mkLuaInline;
  mkBindOpts = opts: key: action: description: {
    _args = [
      key
      (mkLuaInline action)
      (opts // { inherit description; })
    ];
  };
  mkExecBindOpts =
    opts: key: cmd: description:
    mkBindOpts opts key "hl.dsp.exec_cmd([=[${cmd}]=])" description;

  # Launch GUI/terminal apps inside UWSM app.slice (prefer fast uwsm-app daemon client, fall back to uwsm app / direct exec)
  uwsmExec =
    cmd:
    "if command -v uwsm-app >/dev/null 2>&1; then exec uwsm-app -- ${cmd}; elif command -v uwsm >/dev/null 2>&1; then exec uwsm app -- ${cmd}; else exec ${cmd}; fi";

  # Fall back to config.launch.app inside the single /bin/sh that Hyprland's exec dispatcher spawns
  withAppFallback =
    cmd:
    let
      bin = builtins.head (lib.splitString " " cmd);
    in
    if cmd == config.launch.app then
      cmd
    else if cmd == config.term.newWindow then
      "if command -v ${lib.escapeShellArg bin} >/dev/null 2>&1; then exec ${cmd}; else exec ${config.launch.app}; fi"
    else if lib.hasPrefix "/nix/store/" bin then
      uwsmExec cmd
    else
      "if command -v ${lib.escapeShellArg bin} >/dev/null 2>&1; then ${uwsmExec cmd}; else exec ${config.launch.app}; fi";
in
{
  inherit mkBindOpts mkExecBindOpts;
  mkBind = mkBindOpts { };
  mkExecBind = mkExecBindOpts { };
  mkAppExecBind =
    key: cmd: description:
    mkExecBindOpts { } key (uwsmExec cmd) description;
  mkPopupAppExecBind =
    popupRule: key: cmd: description:
    mkExecBindOpts { } key "${popupRule} ${uwsmExec cmd}" description;

  # Move focused window in `dir` ("l", "r", "u", "d"):
  # When exiting a multi-window group in dwindle, preselect `dir` and pop out into the group's own
  # container so the group's height (u/d) or width (l/r) is divided even with no neighbor in `dir`.
  mkGroupMoveBind =
    key: dir: description:
    mkBindOpts { } key (lib.replaceStrings [ "@dir@" ] [ dir ] (
      builtins.readFile ./script/group-move.lua
    )) description;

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
