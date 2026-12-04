# Security policy

## Reporting a vulnerability

Please report security problems privately, not in a public issue. On this repository, go to **Security › Report a vulnerability**.

**Never include real student data.** A small synthetic file that reproduces the problem is ideal. This is a volunteer project, so replies come as soon as possible.

Things worth reporting include a name or personal detail that survives in an output file, data recoverable from a covered PDF or image without the password, a way to read the vault or an embedded backup without the password, and any network access by the app.

## Threat model

### What the app is designed to protect

- **The copies you share.** An AI provider, or anyone who later sees a shared copy, should not learn students' names or the personal data the app detects (IDs, phone numbers, emails, IBANs, birth dates). That includes data in places people forget about: sheet names, comments, tracked changes, document properties, photo metadata, PDF attachments, text hidden under black boxes, cropped page areas.
- **The vault at rest.** Someone who gets the vault file or one of its automatic backups, but not the password, should not be able to read it.
- **Embedded backups.** Someone who gets a copy that carries an encrypted backup, but not the password, should not be able to read the names in it.

### What it does not protect against

- **Your own unlocked session.** Malware or a person using your Mac while the vault is unlocked. The app locks itself after inactivity, on screen lock and on sleep, which narrows this window but doesn't remove it.
- **Weak passwords.** The vault and embedded backups can be attacked offline by guessing passwords. PBKDF2 makes each guess slow, but it can't save a short or common password. Use a long passphrase. If a copy will travel beyond your control, you can turn embedded backups off.
- **Indirect identification.** Context ("the class delegate's brother"), rare facts, writing style, faces in photos, and handwriting that OCR misses. The side-by-side review and manual boxes are there for this, but only a person can judge it.
- **What happens after you share a copy.** Pseudonymized data is still personal data under the GDPR (Art. 4(5)).

## Cryptography

- **Vault:** AES-256-GCM (CryptoKit). The key is derived from your password with PBKDF2-HMAC-SHA256, a random salt and 600,000 iterations (CommonCrypto). The file is written atomically with `0600` permissions. Before each save, the previous version is copied next to it (still encrypted), so a failed save can't destroy the vault. That copy is deleted when you change the password or delete students.
- **Embedded backups** (an extra spreadsheet column, a hidden manifest in folders, XMP metadata in covered PDFs and images): sealed with AES-GCM under the vault key. They carry the salt and iteration count, so a new vault created with the same password can open them. After a password change, older backups stay readable with the old password, and the vault keeps the old keys, encrypted, for that purpose.
- **Touch ID:** the password is encrypted with a Secure Enclave key that requires the currently enrolled biometrics and never leaves this device.
- **History:** stored inside the encrypted vault, and it only records codes.

## Network

The app contains no networking code. It makes no telemetry calls, no update checks and no AI requests. Office files are unpacked and repacked with macOS's own `/usr/bin/ditto` and `/usr/bin/zip`.
