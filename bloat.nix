# This module intentionally inflates the closure size to
# test image builder performance
{ pkgs, ... }:
{
  # Pull the build-closure of everything in the run-time closure in as well
  system.includeBuildDependencies = true;

  # Add firefox, or any other package with a recently big dependency tree.
  environment.systemPackages = [
    pkgs.firefox
  ];
}
