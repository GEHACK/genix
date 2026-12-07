{ loom_url, ... }:
{
  services.loomd.label = "team";
  monitoring.enable = true;
  violations = {
    enable = true;
    role = "station";
    loomUrl = loom_url;
  };
}
