# Horos ROI Training Approval Contract

Phase 1 collects explicitly reviewed examples. It does not train or run a neural
network. Clinical ROI editing, undo/redo, DICOM SEG persistence, and autosave remain
independent of the training repository.

## Using Approval Capture

1. Review and correct an ROI in the Metal viewer. Finish any active drag or sphere
   creation and wait for image refinement to finish.
2. Choose `Approve ROI for Training...` from the ROI menu. On first use, choose an
   authorized private data location. Horos creates a `HorosROITraining` child
   folder; selecting that folder again reopens it.
3. Enter a reviewer identifier/alias, tumour type/cohort, and a versioned boundary
   definition. Confirm authorization, complete 3D review, and completed retrieval.
4. Review includes the entire lesion and source voxels within a patient-LPS cube
   centred on the ROI. Its half extent includes the ROI bounding radius, voxel
   interpolation and manual deformation bounds, plus 10 mm. This is a review
   region, not the eventual neural-network crop.
5. Saving copies source DICOM files and rasterizes the corrected ROI off-main.
   Changing the ROI or source frames, or closing its window during export,
   prevents approval publication. Editing another ROI or an asynchronous volume
   estimate does not invalidate an otherwise unchanged approval request.
6. Reapproval creates a new immutable revision that supersedes the previous one.
   `Withdraw Training Approval...` lets you select a saved revision, records a
   reason, and excludes it from future datasets without changing any saved mask
   or clinical ROI. The selected ROI's latest approval is preferred in the list.

The menu reports whether the current ROI content matches a saved approval.
Changing it does not rewrite that approval; undoing exactly back to the saved
content can match again. Previously approved immutable examples remain historical
reviewed snapshots until superseded or explicitly withdrawn. Clinical ROI deletion
does not erase or withdraw a training example; use the withdrawal list even after
deleting the clinical ROI. No training export is triggered by autosave or editing.

## Data Location and Privacy

Directory permissions are `0700` and artifacts use `0600`. The location cannot be
inside a Git checkout/worktree; symlinks are not accepted for repository directories
or copied source artifacts. An advisory lock permits one Horos process per
repository. Use authorized encrypted storage and an appropriate backup/retention
policy; the exporter does not encrypt or de-identify DICOM images.

Original DICOM files, ROI authoring metadata, and source identifiers are patient
data. Patient grouping is a repository-salted hash of Patient ID and its issuer,
not anonymization. Reconcile identities before combining datasets from different
repositories or patients known under different IDs.

## Bundle Layout

An example is published only by renaming a complete pending directory into
`approvals/<approval UUID>/`. Artifacts are copied or written and synchronized
before publication. An interrupted export under `.pending/` is never an approval.
Hidden pending withdrawal files are likewise ignored during reload.

```text
HorosROITraining/
  repository.json
  .repository.lock
  .pending/
  approvals/<approval UUID>/
    approval.json
    roi.json
    correction-history.json
    geometry.json
    labels.uint8.raw
    reviewed.uint8.raw
    sources/000000.dcm
    sources/000001.dcm
  withdrawals/<event UUID>.json
```

`approval.json` uses `horos.seedseg.approval.v1`. It records approval and scope
identifiers, the superseded approval ID, commit timestamp as Unix seconds,
patient group, reviewer, cohort, boundary definition, confirmations, ROI content
fingerprint, voxel counts, and SHA-256 hashes of every payload artifact. Volume
estimates and modification timestamps are excluded from the content fingerprint.
Source copies are deduplicated within each approval, not shared across approvals.

`geometry.json` uses `horos.seedseg.source-frames.v1`. It defines patient LPS
millimetres and voxel centres, sorted frame order, image dimensions, spacing,
orientation, origin, SOP/series/study/Frame of Reference UIDs, zero-based original
frame indices, relative source filenames, and source hashes. No regular 3D affine
or interpolated spacing is invented for irregular stacks.

Both raw masks contain one UInt8 per source pixel, with columns fastest, then rows,
then the frames listed in `geometry.json`. Labels are `0` background and `1`
selected lesion. `reviewed.uint8.raw == 0` means unknown, not negative ground truth.
The corrected authoring shape is evaluated on source voxel centres, including
manual anchor deformation. It is not copied from the potentially undeformed
baseline voxel field. Empty masks, lesions touching source-volume boundaries,
missing patient-space geometry, mixed sources, and duplicate spatial planes fail.

`roi.json` preserves the complete editable ROI, including its high-resolution voxel
field where available. `correction-history.json` contains deduplicated snapshots
from the effective session undo branch and the final ROI. History is bounded by
the existing undo limit and is not a complete click log or a claim of known model
provenance. Canceled drags and the redo branch are excluded. Restored ROIs may have
only their current authoring snapshot.

Withdrawal events use `horos.seedseg.withdrawal.v1` and identify the approval,
reviewer, time, and reason. A future dataset builder must use the newest approval
per scope, exclude it if withdrawn, never resurrect older superseded approvals,
verify artifact hashes and training permissions, and split by reconciled patient
group. A changed image/label definition requires a new explicit approval. Existing
trained models cannot be untrained merely by writing a withdrawal event.

## Validation Boundary

`Scripts/test_roi_training_approvals.py` checks source contracts and pure Python
reference lifecycle/geometry cases without compiling or executing Swift.
The project file can be inspected with `plutil -lint`; neither check is a build.

Runtime follow-up must cover approval/reload, reapproval, withdrawal/reload,
multiframe images, oblique images, missing geometry, foreground at volume edges,
edit/undo during export, canceled dialogs, window closure, disk-full/permission
failure, repository locking, and partial/crashed publication. Verify that ordinary
ROI editing and DICOM SEG autosave remain unchanged. These runtime checks have not
been performed as part of the no-build implementation.
