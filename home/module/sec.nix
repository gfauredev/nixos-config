{ pkgs, ... }: # OSINT & security testing utilities
{
  home.packages = with pkgs; [
    hashcat # Password cracker
    hashcat-utils # Password cracker utilities
    john # Ripper
    maigret # Search people on social media accounts
    mitmproxy # MITM
    sherlock # Search people on social media accounts
    sqlmap # SQL injections
    social-engineer-toolkit # Pentest framework
    thc-hydra # Pentesting tool
    wireshark # Network protocol analyzer
  ];
}
