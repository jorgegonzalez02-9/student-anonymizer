<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Student Anonymizer icon">
</p>

<h1 align="center">Student Anonymizer</h1>

<p align="center">
  <b>Use AI with your class files without handing over your students' names.</b><br>
  A native macOS app for teachers. It swaps student names and personal data for codes before a file goes to any AI assistant, then puts the real names back when the answer comes back. Everything happens on your Mac.
</p>

<p align="center">
  <a href="https://github.com/jorgegonzalez02-9/student-anonymizer/actions/workflows/ci.yml"><img src="https://github.com/jorgegonzalez02-9/student-anonymizer/actions/workflows/ci.yml/badge.svg" alt="Tests"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-EUPL--1.2-blue" alt="License: EUPL-1.2"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/network-none-brightgreen" alt="No network access">
  <img src="https://img.shields.io/badge/dependencies-0-brightgreen" alt="No third-party dependencies">
</p>

<p align="center"><a href="README.es.md">Leer en español</a></p>

<p align="center">
  <img src="docs/images/text.png" width="760" alt="The Text tab: an original Spanish note on the left, and on the right the version for the AI, where names became ALU-001 and ALU-002 and the email and phone became [EMAIL-1] and [PHONE-1]. Below, the app asks what to do with two doubtful first names.">
</p>

## Why this exists

Teachers hear two things at once: *use AI to save time* and *never put students' personal data into it*. The files where AI helps most (gradebooks, class lists, exams, reports, notes for families) are exactly the ones full of minors' personal data. The GDPR says children's data "merit specific protection" (Recital 38), and many schools and education authorities restrict uploading it to online AI services.

"Just delete the names first" doesn't work on real files. Names hide in sheet tabs, formulas, comments, tracked changes, headers, chart labels, file names, photo metadata, PDF form fields and scanned pages. And once you delete them, you can't connect the AI's answer back to your students.

Student Anonymizer automates the whole round trip on your Mac. Every step can be reversed, and every step is checked.

```mermaid
flowchart LR
    A["📄 Grades.xlsx<br/>María López García · 7.5"] -->|"Anonymize<br/>(on your Mac)"| B["📄 Grades_anon.xlsx<br/>ALU-001 · 7.5"]
    B -->|"you give it to the AI"| C(["🤖 Any AI assistant"])
    C -->|"feedback for ALU-001"| D["📄 Feedback.docx"]
    D -->|"Reveal<br/>(on your Mac)"| E["📄 Feedback for<br/>María López García"]
```

1. **First run:** choose a password. It encrypts the *vault*, the file that maps each code to a student.
2. **Anonymize:** drop in a file, a folder or some text. If a name is ambiguous, the app asks you. You see **the original and the copy side by side**, and nothing is saved until you approve. Your original is never modified.
3. **Use the AI:** give it the copy. *Copy instructions for the AI* gives you a prompt that tells the AI to keep the codes intact.
4. **Reveal:** drop in what the AI returns. The codes turn back into real names, even if the AI wrote `ALU 001` or `alu‑001`.

## What it handles

| | |
|---|---|
| **Spreadsheets** | `.xlsx`, `.xlsm`, `.csv`, `.tsv`. Cells, sheet names, formulas, comments, `mailto:` links, data-validation lists, headers and footers, charts, tables, pivot caches, authors, properties, thumbnails |
| **Documents and slides** | `.docx`, `.pptx` and their variants. Text split across runs, tracked changes, comments and their authors, headers, notes, text boxes, embedded charts and spreadsheets, properties |
| **PDF** | Text PDFs and scans. Names are covered by their code, a searchable text layer goes underneath, and **links, form fields and bookmarks are kept** (with names replaced) |
| **Images** | JPEG, PNG, HEIC, TIFF, GIF, BMP, WebP. Names covered via on-device OCR; GPS, dates, camera model, thumbnails and Live Photo video are stripped. Also applies to images inside Office files |
| **Folders** | Every file inside, plus file and folder names (`Exam LOPEZ GARCIA, MARIA.pdf` → `Exam ALU-001.pdf`) |
| **Plain text** | `.txt`, `.md`, or anything you paste, plus a system-wide hotkey and a Services menu entry |

### Finding names the way they really appear

- Any order and any separator: `LÓPEZ GARCÍA, MARÍA`, `maria.lopez.garcia`, `MariaLopezGarcia`, `Mª López`.
- Accents, ligatures, words hyphenated across PDF lines, compound given names (`María del Mar`) and OCR typos (fuzzy matching on scans).
- **It asks instead of guessing.** A lone "María" that could be two students goes to a review list with the candidates and the context.
- Other personal data: national IDs (DNI/NIE), phone numbers, emails, IBANs. Birth dates become ages. Each item gets a numbered label (`[PHONE-1]`, `[DNI-2]`) that is stored encrypted, so it comes back on reveal.
- Your own lists: *always hide* (the school's name, nicknames, an address → `[SCHOOL]`) and *never hide* (an author, a street that shares a surname).
- Optionally, people who aren't in your vault, using macOS's on-device name recognition.

<p align="center">
  <img src="docs/images/review.png" width="560" alt="Review sheet listing doubtful names: 'Pedro' (could be one student, suggested replacement ALU-007) and 'María López' (could be two students, suggested mask), each with its context and cell reference.">
</p>

### Covering PDFs and scans without leaking anything

Each page with a name is redrawn as an image with every name covered by its code, and the text (already with codes) goes underneath so the AI can still read it. Nothing stays hidden under the boxes: text under black rectangles, cropped areas, invisible text, annotations, attachments and metadata are all removed. The app then **re-reads every covered area with OCR** to confirm the name is gone. Pages that are skewed or rotated still work.

What was covered travels **encrypted inside the file itself** (AES-GCM, in the PDF or image metadata). Revealing restores the original pixels exactly.

<p align="center">
  <img src="docs/images/compare-pdf.png" width="820" alt="Side-by-side comparison of a scanned exam. On the right, the student's name is covered by ALU-001, the phone number by [PHONE-1], a name split across two lines and a name inside a form field are covered too.">
</p>

### Checked before and after saving

- **Side-by-side review** of every changed cell, paragraph or page. If something was missed, like a handwritten name, type it once to always hide it, or **drag a box over it** on a PDF or image.
- **Verification after writing:** the app reopens every output and checks that no full name remains. In a folder, a file that fails the check is not copied.
- **Profiles** remember which column means what for files you prepare often, such as your school platform's grade export.

<p align="center">
  <img src="docs/images/compare-sheet.png" width="820" alt="Side-by-side comparison of a class list. Surnames and given names become codes like ALU-001, birth dates become ages, and the email column is emptied.">
</p>

## Privacy and security

- **No network access.** The app contains no networking code: no telemetry, no update checks, no AI calls. You can check this yourself in the source. Automatic backups go to a folder you choose (if that folder is in iCloud Drive, iCloud syncs it, and the backups stay encrypted).
- **Vault:** AES-256-GCM, with the key derived from your password by PBKDF2-SHA256 at 600,000 iterations. The file has `0600` permissions and lives in `~/Library/Application Support/AnonimizadorAlumnos/`.
- **Touch ID:** your password is wrapped by a Secure Enclave key that only works with your fingerprint.
- **Auto-lock** after inactivity, on screen lock and on sleep. The history is encrypted and only stores codes.
- **Recover without the vault:** outputs can carry an encrypted backup (an extra Excel column, a hidden manifest in folders, metadata in PDFs and images). With the same password, a new vault recovers the names.
- **Files from someone else's vault** are never decoded with your codes, which would belong to other people. The app uses the file's own encrypted backup and asks for that vault's password.
- **No password recovery.** If you forget it, the names cannot be recovered. That is deliberate.

See [SECURITY.md](SECURITY.md) for the threat model and how to report a vulnerability.

> **Pseudonymization, not anonymization.** Under GDPR Art. 4(5), a code you can reverse is still personal data. This tool greatly reduces what you share, but it doesn't make sharing automatically lawful. Follow your school's policy.

## Limitations

- **Handwriting and blurry scans** can slip through. Always look at the comparison, and draw a box over anything missed.
- **Faces are not covered.** A photo where a student can be recognised is still personal data.
- PDF pages that contain names become images (200 dpi) with a text layer. Buttons with actions and digital signatures are not kept.
- Videos, audio, RAW photos and EMF/WMF images inside Office files can't be read or cleaned. The app warns you that they are there.
- Lone one- or two-letter names (Bo, Li) are not detected, but they are inside a full name.
- Indirect clues ("the class delegate's brother", a nickname that isn't in your lists) are something only you can see.
- Two students with exactly the same name share a code. Tell them apart in the list, for example "Ana Gil (A)".
- No legacy `.xls` files and no password-protected files.
- The interface is in Spanish, Catalan and English, and name handling is tuned for Spanish naming conventions (two surnames, particles). Other conventions work but are less tested.

## Install

1. Download the latest `.zip` from [Releases](https://github.com/jorgegonzalez02-9/student-anonymizer/releases), unzip it and drag the app to *Applications*.
2. The app isn't notarized by Apple yet (that needs a paid developer account), so macOS will block it the first time. Open **System Settings › Privacy & Security** and click **Open Anyway**. Or build it yourself (see below).

Requires macOS 13 Ventura or later. It's a universal app for Apple silicon and Intel.

## Build from source

You need Xcode, or the Command Line Tools with Swift 5.9 or later. There are no third-party dependencies.

```bash
./scripts/build_app.sh            # universal app + dist/Anonimizador-de-Alumnos.zip
./scripts/build_app.sh --native   # faster, for this Mac only
swift test                        # run the test suite
```

With a Developer ID certificate, the same script signs and notarizes the app. See the comments at the top of `scripts/build_app.sh`.

### Project layout

| Path | What it contains |
|---|---|
| `Sources/AnonCore` | The engine, with no UI: vault and crypto, name and personal-data detection, Excel/CSV/Word/PowerPoint rewriting, PDF and image covering, OCR, folders, reveal |
| `Sources/Anonimizador` | The SwiftUI app |
| `Sources/anon-cli` | A developer tool for tests. It takes the password as an argument, so don't use it with real data |
| `Tests/AnonCoreTests` | 113 automated tests, including adversarial PDFs (text hidden under black boxes, cropped or invisible content, attachments), skewed and rotated scans, handwriting fonts and Office files with names in dozens of places |
| `Resources/Localization` | UI strings in Spanish, Catalan and English. `scripts/localize.py` fails if any string is missing |

It uses only Apple frameworks: CryptoKit and CommonCrypto, PDFKit and Core Graphics, Vision (OCR), NaturalLanguage, ImageIO, LocalAuthentication and Security. Office files are unpacked and repacked with macOS's own `ditto` and `zip`. Excel and Word outputs have also been checked by opening them in Microsoft Office.

## Roadmap

- Signed and notarized builds, so the app opens without warnings.
- OpenDocument (`.ods`, `.odt`), used in schools that run LibreOffice.
- Optional on-device face blurring for photos.
- ID formats and naming conventions from more countries.
- Field testing with real school exports and handwritten exams. The data never leaves the teacher's Mac, and nothing real is ever added to this repository.

Ideas and bug reports are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). **Never attach real student data to an issue.**

## How it was made

A teacher designed, directed and tested this app to use AI with their own classes without exposing their students. The code was written with [Claude Code](https://claude.com/claude-code).

## License

Copyright © 2026 jorgegonzalez02-9 and contributors.
Licensed under the EUPL ([European Union Public Licence v1.2](LICENSE)), an open-source licence written for the public sector and available in all official EU languages.
