{
  appdata = {
    type = "mirror";
    devices = [
      "/dev/disk/by-id/ata-Apacer_AS350_512GB_12E207530A1200075346"
      "/dev/disk/by-id/ata-Apacer_AS350_512GB_519907531C2400100271"
    ];
  };

  storage = {
    type = "raidz1";
    devices = [
      "/dev/disk/by-id/ata-ST500DM002-1BD142_W3TH6F8T"
      "/dev/disk/by-id/ata-ST500DM002-1BD142_W3THB6WR"
      "/dev/disk/by-id/ata-ST500DM002-1BD142_W3TH7M4R"
      "/dev/disk/by-id/ata-ST500DM002-1BD142_W3THM7QE"
      "/dev/disk/by-id/ata-ST500DM002-1BD142_W3TGSXZG"
    ];
  };
}
