# Provenance

- `*.sha256`: SHA-256 manifest of the original site files. `*.fingerprint`: hash of that manifest.
- `*.sig`: SSH ed25519 signatures (namespace `file`). Verify: `ssh-keygen -Y verify -f provenance-allowed_signers -I ioannis-a-konstas -n file -s FILE.sig < FILE`
- `*.ots`: OpenTimestamps proofs (Bitcoin). Verify with `ots verify FILE.ots`.
