# Example private Home Manager configuration (secrets, private accounts…)
{ config, ... }:
{
  # Point publicLocation at the nested public submodule when using a private wrapper flake
  publicLocation = "${config.location}/public";
}
