# Shared Nushell alias definitions (used by Home Manager and the Live ISO)
{
  editor ? "hx",
  pager ? "ov",
}:
let
  common = {
    # System
    boot = "bootctl";
    reboot = "systemctl reboot";
    off = "systemctl poweroff";
    sys = "systemctl";
    jo = "journalctl -xfe";
    gc = "systemd-inhibit nh clean all --keep-since 7d --keep 5 --no-direnv"; # Same retention as programs.nh.clean
    limit = "systemd-run --user --scope -p MemoryHigh=66% -p CPUQuota=888%"; # Limit resources
    restrict = "systemd-run --user --scope -p MemoryHigh=33% -p CPUQuota=444%"; # Limit resources aggressively
    # egpu = "hyprctl keyword monitor eDP-1,disable"; # Disable internal monitor
    wcp = "wl-copy";
    wpt = "wl-paste";
    compose = "podman compose";
    # inhib = "systemd-inhibit sleep";
    # Files
    a = "bat"; # Prettier cat to quickly display files in term
    # Trash file(s), Nushell’s rm would use a per-mount trash in execHomeDirs bind mounts, that trash-restore can’t read
    d = "trash-put --verbose";
    dust = "dust --skip-total";
    empty = "trash-empty -i";
    restore = "trash-restore";
    shred = "shred -vu"; # WARN Not useful on CoW FS, use LUKS2 FDE
    wx = "watchexec";
    "7z" = "7zz";
    ## Quickly launch default text editor
    e = editor; # Default text editor
    "." = "${editor} ."; # Open editor in work dir
    ## Quick smart file/directory copy
    c = "systemd-inhibit rsync -v --recursive --update --mkpath --perms -h -P";
    slowc = "systemd-inhibit rsync -v --recursive --update --mkpath --perms -h -P --bwlimit=10000";
    memlimit = "systemd-run --user --scope -p MemoryHigh=100M";
    ## Search
    bd = "br --sort-by-date";
    bs = "br --sort-by-size";
    bc = "br --sort-by-count";
    g = "rg --smart-case"; # --color=always"; # Fast full-text search
    ga = "rga --smart-case"; # --color=always"; # Full text search inside every file
    # Bluetooth & Network
    bt = "bluetoothctl";
    wi = "nmcli device wifi";
    wid = "nmcli device disconnect";
    # Media & Documents
    clic = "klick --auto-connect --interactive";
    clicmap = "klick --auto-connect --tempo-map";
    scanpdf = "scanimage --format=pdf --batch --batch-prompt --progress --mode=color --resolution=400";
    compile-commands = "cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON"; # For LSP
    calc = "kalker"; # Do calculations
    uml = "plantuml -gui"; # Generate UML diagrams
    # Git
    ginit = "git init";
    clone = "git clone --verbose";
    fetch = "git fetch --verbose";
    pull = "git pull --verbose"; # --multiple --jobs=8 --recurse-submodules";
    status = "git status --short --branch";
    logg = "git log --oneline";
    showg = "git show";
    giff = "git diff";
    graph = "git log --graph --oneline --all --decorate";
    remote = "git remote --verbose";
    check = "git checkout";
    branch = "git branch";
    switch = "git switch";
    worktree = "git worktree";
    submod = "git submodule";
    gadd = "git add --verbose";
    unstage = "git restore --staged";
    untrack = "git rm -r --cached";
    commit = "git commit --verbose";
    amend = "git commit --amend";
    unamend = "git reset --soft HEAD@{1}";
    merge = "git merge";
    rebase = "git rebase";
    revert = "git revert";
    stash = "git stash";
    clean = "git clean --interactive -dx";
    geset = "git reset";
    leak = "gitleaks dir --max-target-megabytes 1 --verbose";
    push = "git push --verbose";
  };
in
common
// {
  # System
  re = "exec nu"; # Restart a shell, replacing the current one
  # Files
  m = "mkdir --verbose"; # Quickly create directory
  # Open, single letter
  # x = "start-bg"; # Open with the default tool
  o = "x"; # Open with the default tool
  p = pager; # Default pager (ov)
  uml = "job spawn {plantuml -gui}"; # Generate UML diagrams
  # List
  l = "ls"; # Quickly list files in current directory
  ll = "ls --long"; # List all the data of the files in current directory
  la = "ls --all --long"; # List all the data of all files, hidden included
}
