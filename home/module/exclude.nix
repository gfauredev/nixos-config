_: # Single source of truth for backup excludes and Syncthing ignores (see sync.exclude)
{
  sync.exclude = {
    # Trashes and Syncthing internals
    ".Trash*" = { };
    "Trash" = { };
    "trash" = { };
    ".stfolder".syncthing = false; # Syncthing always ignores its own markers and versions
    ".stversions".syncthing = false;

    # Explicitly local or ignored content (never deleted by Syncthing, kept out of backups)
    "*.local".type = "any";
    "*.ignore".type = "any";
    "*.ignore.*".type = "any";

    # Version control: backups skip bare/working `*.git` names (rsync and restic also match `project.git`
    # directories), Syncthing still syncs `project.git` working trees; `.git` metadata is skipped by both
    "*.git" = {
      type = "file";
      syncthing = false;
    };
    ".git".disposable = true; # Its `/**` globs make rclone (Drive) skip .git directories too

    # Dependencies, environments, caches and build outputs (all regenerable)
    ".direnv".disposable = true;
    ".venv*".disposable = true;
    "venv*".disposable = true;
    ".vagrant".disposable = true;
    "node_modules".disposable = true;
    "__pycache__".disposable = true;
    ".cache".disposable = true;
    "*thumbnails*".disposable = true;
    ".astro".disposable = true;
    "build".disposable = true;
    ".build".disposable = true;
    "target".disposable = true;
    ".target".disposable = true;
    "CMakeFiles".disposable = true;
    "CMakeCache.txt" = {
      type = "file";
      disposable = true;
    };
    "result" = {
      type = "file"; # Nix build symlinks into the store (dangling on other devices)
      disposable = true;
    };
    "result-*" = {
      type = "file";
      disposable = true;
    };
    "lib.typ".backup = false; # Kept as before: Syncthing only

    # Logs, temporary files and OS metadata
    "*.log".type = "file";
    "*.tmp" = {
      type = "file";
      disposable = true;
    };
    ".DS_Store" = {
      type = "file";
      disposable = true;
    };
    "Thumbs.db" = {
      type = "file";
      disposable = true;
    };
    ".directory" = {
      type = "file";
      disposable = true;
    };

    # Large files or directories, marked by name: skipped by small devices and low-space backups
    "*.large" = {
      type = "any";
      large = true;
    };
    "*.iso" = {
      type = "file";
      large = true;
      syncthing = false;
    };
  };
}
