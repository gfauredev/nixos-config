$env.config.hooks.pre_execution = (
  $env.config.hooks.pre_execution?
  | default []
  | append {
    let cmd = (commandline)
    if ($cmd | is-empty) {
      clear --keep-scrollback
      print (ls | table)
      let gs = (try { gstat } catch { null })
      if ($gs != null) and ($gs.repo_name != "no_repository") {
        let dirty = (
          $gs.wt_untracked + $gs.wt_modified + $gs.wt_deleted + $gs.wt_type_changed + $gs.wt_renamed +
          $gs.idx_added_staged + $gs.idx_modified_staged + $gs.idx_deleted_staged + $gs.idx_renamed + $gs.idx_type_changed +
          $gs.conflicts
        )
        if $dirty == 0 {
          let sync = (
            [(if $gs.ahead > 0 { $"↑($gs.ahead)" }) (if $gs.behind > 0 { $"↓($gs.behind)" })]
            | compact
            | str join " "
          )
          let suffix = if ($sync | is-not-empty) { $" [($sync)]" } else { "" }
          print $"(ansi green)($gs.branch)(ansi reset)($suffix) (clean)"
        } else {
          let st = (^timeout 0.5 git status --short --branch | complete)
          if $st.exit_code == 124 {
            print $"(ansi yellow)git status timed out after 0.5s(ansi reset)"
          } else if ($st.stdout | is-not-empty) {
            print -n $st.stdout
          }
        }
      } else {
        print (date now)
      }
      print ""
    } else if ($cmd | path exists) and ($cmd | path type) in [file symlink] {
      let target_type = ($cmd | path expand | path type)
      if $target_type == "file" and not (ls -lD $cmd | get 0.mode | str contains x) {
        print $"Opening ($cmd) with default app, but Nushell will complain command not found"
        start $cmd
      }
    }
  }
)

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
