# Bundled DICOM validator

`dciodvfy.zip` contains only the unmodified `dciodvfy` executable from the official
dicom3tools macOS snapshot `1.00.snapshot.20260927113651`. The prebuilt executable
is universal (`arm64` and `x86_64`) and links only to Apple's system libraries.
It was not rebuilt, patched, thinned, stripped or re-signed during import.

The original archive URL, archive and executable hashes, matching source archive
and license are recorded in `dciodvfy.UPSTREAM.json`. The original copyright
notice is copied unchanged to `dciodvfy.LICENSE.txt` and included in app resources.

The existing metadata validation action still invokes `dciodvfy`. This remains
separate from Horos's in-tree `DICOMValidator` tool and modern DCMTK bridge.

Horos's unpack script replaces the ignored `Binaries/dciodvfy` copy from the
tracked archive. The packaging change is only ZIP compression: the executable
bytes and executable permissions are retained. No other dicom3tools programs
are shipped.

For a future update, select an exact official macOS archive and matching source
archive, extract only `dciodvfy` and `COPYRIGHT`, and refresh the manifest hashes.
Keep the upstream executable and license unchanged. The read-only checks in
`Scripts/test_bundled_dependency_updates.py` verify hashes, architectures and
project references without executing the validator or any build tools.
