{ ... }:
{
  # Start window managers at login on first TTYs (dash login shell reads /etc/profile)
  environment.loginShellInit = builtins.readFile ./loginManager.sh;
}
