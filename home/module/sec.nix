{ pkgs, ... }: # OSINT & security testing utilities
{
  home.packages = with pkgs; [
    john # Ripper
    maigret # Search people on social media accounts
    mitmproxy # MITM
    sherlock # Search people on social media accounts
    sqlmap # SQL injections
    social-engineer-toolkit
  ];
}
