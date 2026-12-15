$env.config.hooks.pre_execution = (
  $env.config.hooks.pre_execution?
  | default []
  | append {
    let cmd = (commandline)
    if ($cmd | is-empty) {
      clear --keep-scrollback
      print (ls | table)
      let st = (^timeout 0.5 git status --short --branch | complete)
      if $st.exit_code == 124 {
        print $"(ansi yellow)git status timed out after 0.5s(ansi reset)"
      } else if $st.exit_code == 0 {
        # let status_lines = ($st.stdout | lines)
        # if ($status_lines | length) == 1 {
        #   let header = ($status_lines.0 | str replace -r '^##\s*' '')
        #   print $"(ansi green)($header)(ansi reset) (clean)" # FIX clean command not found
        # } else if ($st.stdout | is-not-empty) {
          print -n $st.stdout # FIXME No colors
        # }
      } else {
        print (date now)
      }
      print ""
    }
  }
)

# Entering just a non-executable file path opens it with its default app. Nushell can't be told not to
# report the failed command (and pre_execution can't rewrite the line), so the hook's message becomes
# the help line of that error. Overriding Enter instead breaks multiline input and completion menus.
$env.config.hooks.command_not_found = {|cmd|
  let path = ($cmd | path expand)
  if ($path | path type) == "file" and not (ls -lD $path | get 0.mode | str contains x) {
    start $path
    $"Opened ($cmd) with its default app"
  }
}

# Helper: true if $path is equal to $root or inside $root/
def path-under [path: path, root: path] {
  $path == $root or ($path | str starts-with $"($root)/")
}

# A command to toggle between source directories and a mirror directory
def --env mirror [
    mirror_root: path,          # The destination mirror root (eg. /dev/me)
    mirrored_roots: list<path>, # The source roots (eg. ["/home/me/project"])
    ...files: path              # Optional files to move to the destination
] {
  let wd_abs = (pwd --physical)
  let mirror_abs = ($mirror_root | path expand)
  let sources_abs = ($mirrored_roots | each { |it| $it | path expand })
  let move_files_to_dest = {|dest_path|
    if ($files | is-not-empty) {
      for file in $files {
        let file_abs = ($file | path expand)
        if ($file_abs | path exists) {
          print $"Moving ($file) to ($dest_path)"
          mv $file_abs $dest_path
        } else {
          print $"($file) (ansi yellow)not found(ansi reset), skipping"
        }
      }
    }
  }
  for source in $sources_abs {
    if (path-under $wd_abs $source) {
      let target_path = (
        $mirror_abs | path join ($wd_abs | path relative-to $source)
      )
      if not ($target_path | path exists) {
        print $"($target_path) does not exist, creating it"
        mkdir $target_path
      }
      do $move_files_to_dest $target_path
      cd $target_path
      return
    }
  }
  if (path-under $wd_abs $mirror_abs) {
    let relative_path = ($wd_abs | path relative-to $mirror_abs)
    for source in $sources_abs {
      let potential_target = ($source | path join $relative_path)
      if ($potential_target | path exists) {
        do $move_files_to_dest $potential_target
        cd $potential_target
        return
      }
    }
    print $"($relative_path) (ansi red)not found(ansi reset) in any of ($mirrored_roots)"
    return
  }
  print $"($wd_abs) (ansi red)not found(ansi reset) in any of ($mirrored_roots | append $mirror_root)"
}

# cargo install builds (and runs build scripts) in $TMPDIR, but /tmp is noexec:
# use a temporary dir under CARGO_HOME, which is an exec bind mount (filesystem.execHomeDirs)
def --wrapped "cargo install" [...rest] {
  let tmp = ($env.CARGO_HOME? | default ($env.HOME | path join ".cargo") | path join "tmp")
  mkdir $tmp
  with-env {TMPDIR: $tmp} { ^cargo install ...$rest }
}

# Open in background with default app
def x [file] {
  job spawn {start $file}
}

# List
def sl [] {ls | reverse}
def lsd [] {ls | sort-by modified}
def sld [] {ls | sort-by modified | reverse}
def al [] {ls --all --long | reverse}
# Create a directory and cd into it
def --env md [dir: path] {mkdir -v ($dir); cd ($dir)}

# Git (aligned with commitlintrc.yaml; respects staged index when non-empty)
def commit_with_scope [type: string, args: list<string>] {
    let raw = ($args | str join ' ') # Join args into string
    # Everything before first colon is 'scope', everything after is 'msg'
    let parsed = ($raw | parse -r '^(?P<scope>[^:]+):(?P<msg>.*)$')
    let commit_msg = if ($parsed | is-empty) {
        $"($type): ($raw)" # If no colon, fallback to standard format
    } else {
        # Extract and trim spaces around the scope and message
        let scope_raw = ($parsed.scope | first | str trim)
        let msg_raw = ($parsed.msg | first | str trim)
        # Check if the scope ends with the breaking change indicator (!)
        if ($scope_raw | str ends-with '!') {
            let clean_scope = ($scope_raw | str replace -r '!$' '' | str trim)
            [$type '(' $clean_scope ')!: ' $msg_raw] | str join
        } else {
            [$type '(' $scope_raw '): ' $msg_raw] | str join
        }
    }
    let has_staged = (git diff --cached --quiet | complete | $in.exit_code != 0)
    if $has_staged {
        git commit -m $commit_msg
    } else {
        git commit -am $commit_msg
    }
}
def feat [...message: string] { commit_with_scope 'feat' $message }
def fix [...message: string] { commit_with_scope 'fix' $message }
def build [...message: string] { commit_with_scope 'build' $message }
def ci [...message: string] { commit_with_scope 'ci' $message }
def chore [...message: string] { commit_with_scope 'chore' $message }
def docs [...message: string] { commit_with_scope 'docs' $message }
def ops [...message: string] { commit_with_scope 'ops' $message }
def perf [...message: string] { commit_with_scope 'perf' $message }
def refactor [...message: string] { commit_with_scope 'refactor' $message }
def sec [...message: string] { commit_with_scope 'sec' $message }
def style [...message: string] { commit_with_scope 'style' $message }
def test [...message: string] { commit_with_scope 'test' $message }
def upsub [] {git commit -am 'chore: update submodule(s)'; git push}

# Mount usb and Android devices easily
def --env --wrapped usb [...arg] { # USB removable devices
  let usb_dir = ("~/usb" | path expand)
  if (path-under $env.PWD $usb_dir) {
    cd ~ # Leave ~/usb before unmounting
  }
  mount.usb ...$arg # Mount or unmount USB device
  if ($usb_dir | path exists) and (($usb_dir | path expand | path type) == "dir") {
    cd $usb_dir
  }
}
def --env --wrapped mtp [...arg] { # Android devices over USB
  let mount_dir = ("~/mtp" | path expand)
  if (path-under $env.PWD $mount_dir) {
    cd ~ # Leave ~/mtp before unmounting
  }
  if ($mount_dir | path exists) {
    fusermount -u $mount_dir
    try { rmdir $mount_dir }
  } else {
    mkdir $mount_dir
    let res = (aft-mtp-mount ...$arg $mount_dir | complete)
    if $res.exit_code == 0 and ($mount_dir | path type) == "dir" {
      cd $mount_dir
    } else {
      if ($res.stderr | is-not-empty) { print -e $res.stderr }
      try { rmdir $mount_dir }
    }
  }
}

# Display a welcome message once per login session (if within 5 minutes of login)
let welcome_stamp = if ($env.XDG_RUNTIME_DIR? | is-not-empty) {
  ($env.XDG_RUNTIME_DIR | path join "nu-welcome-shown")
} else {
  null
}
if ($welcome_stamp != null) and not ($welcome_stamp | path exists) {
  let recent_login = (
    try {
      let ts = (who | lines | first | parse -r '(?P<dt>\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})' | get dt.0 | into datetime)
      ((date now) - $ts) < 5min
    } catch {
      false
    }
  )
  try { "" | save -f $welcome_stamp }
  if $recent_login {
    fastfetch
  }
  # Remind once per login session if /swap subvolume is mounted without a swapfile
  if ("/swap" | path exists) and not ("/swap/swapfile" | path exists) {
    print $"(ansi yellow)WARNING:(ansi reset) /swap/swapfile is missing. Create it with:"
    for line in ($env.SWAPFILE_INSTRUCTIONS? | default "" | lines) {
      print $"  ($line)"
    }
  }
  # Remove empty directories recreated by apps once per login session
  for dir in [~/Downloads ~/thunderbird] {
    if ($dir | path type) == "dir" {
      try { rmdir $dir }
    }
  }
}

# Unified external completer: full alias expansion, sudo/wrapper unwrapping, Carapace + Fish fallback
def _comp-path-executables [prefix: string] {
  if ($prefix | str contains "/") or ($prefix | str starts-with ".") or ($prefix | str starts-with "~") {
    return null
  }
  let dirs = ($env.PATH | uniq | where { |d| ($d | path exists) and (($d | path type) == "dir") })
  let names = (
    $dirs
    | each { |d|
      try {
        ls --short-names $d
        | where type in [file symlink]
        | get name
        | where { |n| (not ($n | str starts-with ".")) and ($n | str starts-with $prefix) }
      } catch {
        []
      }
    }
    | flatten
    | uniq
    | sort
  )
  if ($names | is-empty) {
    null
  } else {
    $names | each { |n| { value: $n } }
  }
}

def _comp-unwrap-wrapper [spans: list<string>, arg_flags: list<string>] {
  let rest = ($spans | skip 1)
  let n = ($rest | length)
  if $n == 0 {
    return { mode: "wrapper" }
  }
  let last = ($rest | last)
  mut skip_next = false
  mut after_sep = false
  mut cmd_idx = -1
  mut i = 0
  while $i < ($n - 1) {
    let tok = ($rest | get $i)
    if $skip_next {
      $skip_next = false
    } else if (not $after_sep) and ($tok == "--") {
      $after_sep = true
    } else if (not $after_sep) and ($tok in $arg_flags) {
      $skip_next = true
    } else if (not $after_sep) and ($tok | str starts-with "-") {
      # boolean or --flag=value option
    } else if (not $after_sep) and ($tok =~ '^[A-Za-z_][A-Za-z0-9_]*=') {
      # KEY=value environment assignment
    } else {
      $cmd_idx = $i
      break
    }
    $i = $i + 1
  }
  if $cmd_idx >= 0 {
    { mode: "inner", spans: ($rest | skip $cmd_idx) }
  } else if $skip_next {
    { mode: "wrapper" }
  } else if (not $after_sep) and ($last | str starts-with "-") {
    { mode: "wrapper" }
  } else {
    { mode: "cmd", prefix: $last }
  }
}

def _comp-carapace [spans: list<string>] {
  if (which carapace | is-empty) {
    return null
  }
  let out = (
    with-env {
      CARAPACE_SHELL: 'nushell'
      CARAPACE_SHELL_ALIASES: (scope aliases | get name | uniq | str join "\n")
      CARAPACE_SHELL_BUILTINS: (help commands | where category != "" | get name | each { split row " " | first } | uniq | str join "\n")
      CARAPACE_SHELL_FUNCTIONS: (help commands | where category == "" | get name | each { split row " " | first } | uniq | str join "\n")
      CARAPACE_SHELL_VARIABLES: (scope variables | get name | uniq | str join "\n")
    } {
      ^carapace $spans.0 nushell ...$spans | complete
    }
  )
  if $out.exit_code != 0 or ($out.stdout | str trim | is-empty) {
    return null
  }
  let parsed = (try { $out.stdout | from json } catch { null })
  if $parsed == null or ($parsed | is-empty) {
    return null
  }
  # Reject Carapace error sentinels (e.g. "ERR" / "_" when a dynamic helper is unavailable) so Fish can take over
  if ($parsed | any { |it| ($it.value? | default "") == "ERR" }) {
    return null
  }
  $parsed
}

def _comp-fish [spans: list<string>] {
  if (which fish | is-empty) {
    return null
  }
  let cmdline = ($spans | str join " ")
  let out = (^fish --command 'complete --do-complete=$argv[1]' -- $cmdline | complete)
  if $out.exit_code != 0 or ($out.stdout | str trim | is-empty) {
    return null
  }
  let quote_chars = ['\' ',' '[' ']' '(' ')' ' ' "\t" "'" '"' '`']
  let rows = (
    $out.stdout
    | lines
    | where { |line| $line | is-not-empty }
    | each { |line|
      let parts = ($line | split row "\t")
      let raw_val = ($parts.0? | default "")
      let desc = ($parts.1? | default "")
      let need_quote = ($quote_chars | any { |ch| $ch in $raw_val })
      let val = if $need_quote and ($raw_val | path exists) {
        let expanded = if ($raw_val | str starts-with "~") {
          $raw_val | path expand --no-symlink
        } else {
          $raw_val
        }
        $'"($expanded | str replace --all "\"" "\\\"")"'
      } else {
        $raw_val
      }
      { value: $val, description: $desc }
    }
    | where { |r| $r.value | is-not-empty }
  )
  if ($rows | is-empty) {
    null
  } else {
    $rows
  }
}

def _comp-complete [spans: list<string>, depth: int = 0] {
  if ($spans | is-empty) or $depth > 4 {
    return null
  }
  let raw_cmd = ($spans.0 | str trim --left --char '^')
  let spans = if $depth == 0 {
    let expanded = (scope aliases | where name == $raw_cmd | get -o 0.expansion)
    if $expanded != null {
      let alias_tokens = ($expanded | split row --regex '\s+' | where { |t| $t | is-not-empty })
      $spans | skip 1 | prepend $alias_tokens
    } else {
      $spans | skip 1 | prepend $raw_cmd
    }
  } else {
    $spans | skip 1 | prepend $raw_cmd
  }
  if ($spans | length) <= 1 {
    return null
  }

  let cmd = $spans.0
  let wrapper_flags = match $cmd {
    "sudo" => [
      "-u" "--user" "-g" "--group" "-h" "--host" "-p" "--prompt"
      "-r" "--role" "-t" "--type" "-C" "--close-from" "-T" "--command-timeout"
      "-D" "--chdir" "-R" "--chroot" "-U" "--other-user"
    ]
    "doas" => ["-u" "-C"]
    "systemd-inhibit" => ["--what" "--who" "--why" "--mode"]
    "env" => ["-u" "--unset" "-C" "--chdir" "-S" "--split-string"]
    "nice" => ["-n" "--adjustment"]
    _ => null
  }
  if $wrapper_flags != null {
    let unwrapped = (_comp-unwrap-wrapper $spans $wrapper_flags)
    if $unwrapped.mode == "inner" {
      return (_comp-complete $unwrapped.spans ($depth + 1))
    } else if $unwrapped.mode == "cmd" {
      return (_comp-path-executables $unwrapped.prefix)
    }
  }

  let cara = (_comp-carapace $spans)
  if $cara != null {
    return $cara
  }
  _comp-fish $spans
}

$env.config = ($env.config? | default {})
$env.config.completions = ($env.config.completions? | default {})
$env.config.completions.external = {
  enable: true
  max_results: 100
  completer: {|place|
    let spans = if ($place | describe) =~ "record" { $place.command } else { $place }
    _comp-complete $spans
  }
}
