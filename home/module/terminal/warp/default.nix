{ pkgs, ... }: {
  programs.warp-terminal = {
    enable = true;
    package = pkgs.warp-terminal.override { waylandSupport = true; };
  };
}
