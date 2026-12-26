OPTIONAL PAYLOAD

Anything in this folder rides inside the Trinity Linux ISO and
lands on the new machine at /opt/trinity/payload/ during install.

If the OpenClaw Docker tarball goes in here before the ISO is
built, the provisioner stages it into ~/openclaw on the new
system automatically. Empty is fine - the scaffold is created
either way and the status report says what it found.
