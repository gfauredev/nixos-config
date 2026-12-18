# Workaround for NixOS/nixpkgs#598216: nh's Nushell completer, with the `{|place| ...}` signature (Nushell >= 0.116)
$env.config.completions.external = (
  $env.config.completions.external?
  | default { enable: true }
  | upsert completer {
    let previous = $env.config.completions.external.completer?
    {|place|
      let spans = $place.command
      if ($spans | is-not-empty) and ($spans | first) == "nh" {
        COMPLETE=nu ^nh -- ...($spans | skip 1) | from json
      } else if $previous != null {
        do $previous $place
      }
    }
  }
)
