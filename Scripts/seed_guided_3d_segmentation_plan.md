# Horos Seed Guided 3D Segmentation Implementation Plan

Create a Horos-specific model that turns a user-placed seed into an editable 3D
lesion segmentation. Collect explicitly approved corrections as training examples,
and improve future predictions through evaluated, versioned model updates. Keep
patient data local by default and make Apple Silicon a supported execution target.

This is an implementation proposal, not an implemented or clinically validated
segmentation system. The first deliverable is trustworthy approval capture, not a
large neural network. No builds are part of this planning task.

## Scope and Initial Decisions

- Start with one tumour type, anatomy, and MRI sequence protocol. The proposed
  first input is a single post-contrast T1 series; confirm the target cohort before
  collecting labels. Do not initially combine unrelated tumour types.
- Segment the lesion identified by a seed, not every possible tumour in the scan.
  Separate seeds identify separate target instances.
- Use a binary target definition: background and the selected lesion. Define
  inclusion of necrosis, cavities, vessels, postoperative change, and edema in a
  written annotation guideline before training. Do not infer those rules from
  existing ROI names.
- Preserve manual correction, undo/redo, ordinary ROI autosave, and DICOM SEG.
  Model use and contributing examples for training are separate opt-in actions.
- Defer whole-scan detection, multiple tissue classes, multimodal registration,
  federated learning, and continuously changing production weights.

The remaining scope decisions are the initial lesion cohort, permission to use
its images and labels for training, annotation/review responsibility, and the
reference Apple Silicon machine. These determine data sufficiency and acceptance
thresholds; none is resolved by selecting a larger computer.

## Existing Horos Integration Points

| Existing component | Reuse and required extension |
| --- | --- |
| `Horos/Sources/MetalViewer/MetalViewerModels.swift` | Reuse tumour seed IDs and DICOM patient coordinates. Add signed foreground/background interactions without changing existing persisted positive seeds. |
| `Horos/Sources/MetalViewer/MetalViewerWindowController.swift` | Reuse off-main ROI requests, generation checks, and ROI snapshot checks. Add model requests, cancellation, and explicit approval actions. |
| `Horos/Sources/MetalViewer/MetalStudyROI.swift` | Reuse editable voxel fields and undo. Add prediction provenance and revision tracking; autosave must not imply training approval. |
| `Horos/Sources/MetalViewer/MetalStudyROISegBridge.h` and `.mm` | Reuse source-frame SEG rasterization and clinical persistence. Keep immutable approval snapshots separate from mutable autosaved SEG files. |
| `Horos/Sources/MetalViewer/Metal3DViewerWindowController.swift` | Reuse helper launch/progress concepts, but decouple the new model input from the 3D display crop and display resampling. |
| `Scripts/metal3d_dicom_geometry.py` | Reuse tested coordinate/resampling concepts behind a strict geometry path. Existing shape-resize and diagonal-affine fallbacks are not acceptable for training or the new model. |
| `Scripts/metal3d_tumor_segmentation_contract.md` | Preserve the existing helper and its 0/1/2/4 tumour-tissue labels. Introduce a separately versioned seed-model contract. |

The current nnU-Net helper enables MPS CPU fallback and can resolve an unavailable
requested device to CPU. Existing seed adapters can fabricate a seed-sphere mask
when prediction misses the seed. The new backend must instead report the actual
device and an explicit failure or empty result. It must not present a synthetic
sphere as a successful neural-network prediction or training target.

## User Workflow and Approval Capture

1. The user enables seed segmentation and places a seed. Horos captures an
   immutable source/geometry snapshot, prepares the crop, and requests a mask.
2. The proposed mask appears as an unapproved editable ROI. A foreground click
   requests inclusion; a background click requests exclusion. Explicit brush or
   voxel edits remain authoritative and must not be silently erased by inference.
3. The user reviews the lesion in orthogonal planes and corrects it. Ordinary
   autosave continues, but none of these intermediate states enters training.
4. `Approve for Training` requires permission to contribute the case, the target
   label definition, and confirmation that the complete 3D target and surrounding
   background in the designated review region were reviewed.
5. Approval commits a self-contained, immutable case revision. Show success only
   after images, masks, manifest, checksums, and approval record are durable. A
   failed export leaves the ROI usable but the training example unapproved.
6. Editing an approved ROI makes its current state unapproved. A new approval
   supersedes the prior revision for future datasets without overwriting it.
   Withdrawal excludes a revision from future training and promotion; record
   affected previous models for review rather than claiming to untrain them.

Capture ROI and source revisions together before exporting. Workers receive
immutable value snapshots, not live UI or managed database objects. If the ROI,
source frames, or registration changes during export, do not mark the current ROI
approved; discard the pending approval and request a fresh review. Publish a
completed bundle atomically so interrupted exports never enter a dataset.

Add a free voxel/brush correction path if the current landmark editing cannot
express the required boundary. The neural network and random-walker optimizer
must not restrict what the clinician can approve. Keep optional image-guided
refinement separate, record its use, and do not automatically run it over every
model output until its effect has been evaluated.

### Approval Bundle

Store bundles outside the repository, in a user-selected protected data location;
use Horos Application Support only as the default local index location. Do not
depend on temporary helper directories or a mutable database path for reproducible
training. An approval bundle contains:

| Artifact | Required content |
| --- | --- |
| Case manifest | Schema version, pseudonymous patient group, case/lesion IDs, approval revision, reviewer ID, UTC timestamp, label-definition version, and training permission. |
| Source identity | Ordered SOP Instance UIDs and frame indices, series and Frame of Reference identifiers, file/content hashes, and source acquisition/geometry metadata. Keep identifying mappings separately protected. |
| Image data | Losslessly stored decoded source intensities and complete spatial metadata, or a protected immutable DICOM snapshot. Record rescale and decoding provenance. Never store screenshots as model inputs. |
| Labels | Final reviewed binary mask in the reference source geometry and a separate reviewed-region mask. Voxels outside that region are unknown, not negative examples. |
| Prediction | Original pre-correction mask and, when available, float probabilities, checkpoint hash, threshold, preprocessing version, and effective execution backend. |
| Interactions | Ordered seeds, signed clicks, and committed edits with coordinates, coordinate system, ROI revision, and elapsed interaction time. Exclude canceled drags and undone edits from the effective prompt state. |
| Export metadata | Crop and normalization parameters, voxel-to-patient transforms, software versions, checksums, and links to the clinical DICOM SEG. |

Prefer full source-frame labels plus the known/reviewed-region mask as the durable
target; derive model crops reproducibly. Preserve a higher-resolution authoring
mask where available and record any rasterization loss. Reject approvals where
the target appears truncated by the review-region boundary until review expands
that region. An untouched prediction may be accepted only after explicit review.

Local bundles still contain sensitive patient data. Use restrictive filesystem
permissions, approved encrypted storage/backups, retention and withdrawal rules,
and no image/identifier logging. Pseudonymization alone is not de-identification.
Any later shared dataset needs a dedicated de-identification and authorization
step, including identifiers in filenames and manifests and burned-in pixel text.

## Geometry and Model Contract

Create `horos.seedseg.job.v1`, `horos.seedseg.result.v1`, and
`horos.seedseg.approval.v1`. The new job records the selected lesion, all effective
prompts, optional prior mask, source identities, input/output array layout, physical
geometry, preprocessing version, model hash, and request generation. It must
contain no assumptions derived from WW/WL, zoom, screen position, or scout size.

- Use DICOM patient LPS millimetres as the canonical interchange coordinates.
  Array payloads use `z,y,x` with x fastest; affines map voxel `x,y,z` centres to
  patient space. Record layout and matrix conventions explicitly.
- Validate geometry for every included source frame, including enhanced/multiframe
  objects. A Frame of Reference match alone does not imply identical voxel grids.
  Fail on missing/ambiguous geometry rather than resizing by array shape.
- Sort and resample using physical positions and orientations. Reject or explicitly
  handle gaps and irregular spacing; mark unsampled/padded areas invalid. Do not
  let an affine disguise an irregular stack as uniformly sampled data.
- Decode original numeric intensities; apply the documented physical rescale and
  modality-specific normalization, never the display window. Keep geometry math
  in CPU float64 and network tensors in float32 initially.
- Start with a fixed `128 x 128 x 128` patch at a cohort-specific spacing. A 1 mm
  prototype grid covers approximately 128 mm per side; smaller lesions may need
  finer sampling. Freeze the chosen spacing in each model profile and validate
  that resampling preserves the smallest target lesions.
- Centre the initial crop on the seed, not on the training ground-truth centroid.
  Training crop selection must reproduce inference, including off-centre seeds.
- Resample intensities/probabilities continuously and discrete labels/review masks
  with nearest-neighbour semantics. Reproject probabilities once to the source
  reference grid before thresholding; retain the transform chain for ROI editing.
- If foreground approaches the crop boundary, flag truncation. Permit bounded
  crop expansion with overlapping patches at the same spacing, or require a
  larger-crop model profile. Never silently downsample a large lesion or approve
  a clipped result as complete.

Output is a float32 target-membership score volume plus an explicit binary label
schema, validity information, timing, and warnings. Scores are not a calibrated
clinical confidence estimate. Do not silently reinterpret the legacy tumour-core,
edema, and enhancement labels as this binary selected-lesion task.

## Network and Training Design

Use a compact residual 3D U-Net built from standard PyTorch layers. Start with
feature widths `16,32,64,128,256`, four downsampling stages, small-batch-compatible
normalization, and one logit output. Freeze exact layers only after checking the
MPS forward/backward operator path; Core ML exportability is a second criterion,
not an assumption. MONAI provides reusable medical-imaging components, while the
application-specific model, training configuration, and weights remain ours.
[MONAI framework](https://github.com/Project-MONAI/MONAI).

The initial tensor has five channels: normalized image, foreground prompt map,
background prompt map, previous mask, and valid-image mask. Use Gaussian prompt
maps defined in millimetres, initially sigma 2 mm. Initial inference has one
foreground seed and zero negative/prior channels. Later requests include the
effective prompts and prior result, with explicit voxel edits retained separately
as hard user constraints. Multisequence inputs require a new model profile and
explicit registration validation, not guessed channel substitution.

Use loss over reviewed valid voxels only: equal-weight soft Dice and binary
cross-entropy as the initial baseline. Use AdamW at an initial learning rate of
`1e-3`, batch size 1 or 2, and gradient accumulation where needed. Select schedule,
regularization, and stopping on validation data, not the held-out test set. These
are starting hyperparameters, not established performance claims.

Train both one-seed initial inference and correction sequences. Simulate internal
and near-boundary seeds across the target; generate subsequent foreground clicks
from false-negative regions and background clicks from false-positive regions.
Use actual interaction histories as additional examples. Sample previous masks
from model rollouts and realistic perturbations, not perfect labels masquerading
as predictions. Include misplaced seeds, nearby look-alike structures, and
appropriately reviewed empty targets to exercise explicit failure/empty behavior.
DeepEdit demonstrates joint segmentation and click-conditioned training.
[DeepEdit training scheme](https://github.com/Project-MONAI/MONAILabel/wiki/DeepEdit).

Apply spatial augmentation jointly to images, labels, validity masks, and prompts;
use intensity augmentation appropriate to the chosen MRI protocol. Prevent label
or preprocessing statistics from crossing dataset splits. Start with random
weights and compare against appropriately licensed pretrained initialization only
as a separate experiment; retain each dataset and checkpoint's permitted uses.

### Cohort and Model Updates

- Collect 10 to 20 diverse approved patient cases first to audit geometry, labels,
  and training mechanics. This is a workflow pilot, not a clinical validation set.
- Plan an initial learning-curve study with roughly 50 to 100 patients in one
  defined cohort if available. No particular count guarantees adequate accuracy;
  larger or more varied tasks may need substantially more data.
- Split by patient before generating crops or interactions. Keep every lesion,
  series, and time point from that patient in one partition; prevent duplicates
  from public and local datasets crossing partitions. Use grouped validation when
  the pilot is small, and retain a separate locked test cohort for promotion.
- Fine-tune periodically on new approvals mixed with representative older cases.
  Never train inside a drag interaction or change the active model mid-session.
  A provisional trigger is 20 additional approved patients, not a medical rule.
- Sample routine cases as well as failures. Later, prioritize disagreement,
  difficult boundaries, and high editing effort for review without making the
  training set consist exclusively of difficult cases.
- Version dataset snapshots, source hashes, split assignments, training code,
  preprocessing, seeds, checkpoints, and evaluation. Model manifests list the
  approval revisions used; superseded revisions never duplicate patient weight.

## Apple Silicon Execution

The first supported backend is a pinned, native arm64 Python/PyTorch environment
using `device="mps"`, for both inference and experimental training. PyTorch's MPS
backend maps training and inference to Apple's GPU stack; support for the complete
chosen model still needs operator-level checking.
[PyTorch MPS backend](https://docs.pytorch.org/docs/stable/notes/mps.html).

Use one long-lived local helper to load the checkpoint and cache a prepared crop
per source revision/lesion. Avoid launching Python and decoding a full study on
every click. Use bounded local IPC, request IDs, per-user access controls, atomic
file payloads, and a versioned manifest; do not expose an unauthenticated network
service. Keep independent target/session state and a bounded inference queue.
Run at most one GPU inference per helper initially and coalesce obsolete requests.

Disable automatic MPS-to-CPU operator fallback in the new backend's qualification
environment. If an operator is unsupported, fix/change it or declare a deliberately
selected CPU mode. Require explicit consent before whole-model CPU fallback and
report backend/dtype in every result. Existing nnU-Net fallback settings must not
leak into this process. PyTorch documents the fallback switch explicitly.
[MPS environment variables](https://docs.pytorch.org/docs/stable/mps_environment_variables.html).

Start with eager float32, no CUDA-only extensions, no CUDA-specific pinned-memory
assumptions, and no automatic mixed precision dependency. Optimize precision,
batching, and compilation only after correctness and measured benefit. Preserve
allocator safety limits and headroom for the viewer; training is an explicit idle
or background task with pause/checkpoint controls, not competing interactive work.

For native deployment, later export the fixed-shape tensor forward pass to Core ML
and implement identical Swift preprocessing and postprocessing. Keep crop expansion
and interaction control outside the exported graph. Qualify numerical agreement,
thresholded masks, supported compute units, memory, and latency against MPS. Core
ML conversion does not guarantee GPU-only or Neural Engine execution of the model.
Retain the MPS helper until the native path meets the same acceptance checks.
[Apple PyTorch conversion workflow](https://apple.github.io/coremltools/docs-guides/source/convert-pytorch-workflow.html).

Metal remains responsible for rendering and optional ROI refinement. Tensor
materialization for neural-network computation is intentional; a zero-copy
MTLTexture bridge and a custom Metal backpropagation engine are not prerequisites.

### Hardware Decision Gate

Measure a representative smaller Apple Silicon Mac and the proposed Studio using
the same checkpoint, crop, software versions, and cases. Record cold/warm latency,
preprocessing, GPU work with synchronized timings, IPC, ROI import, peak memory,
swap, training step time, and viewer responsiveness. Test with training disabled
first and then deliberately assess any simultaneous workload.

Provisional interaction targets are warm seed-to-visible-mask p95 at most 2 s and
warm correction p95 at most 1 s. Measure cold startup separately. These are
engineering goals to test, not promised performance. Treat image/crop preparation
and memory copies as first-class costs, not just neural-network kernel time.

512 GB memory is optional capacity for larger experiments and caches, not the
baseline requirement. Do not size the model to consume it. If MPS training is
impractically slow, keep Apple Silicon inference and move training to an authorized
CUDA machine without changing approval bundles or the Horos interface. Do not buy
the largest configuration solely for this network before these measurements.

## Delivery Sequence and Acceptance Gates

| Phase | Deliverables | Exit criteria |
| --- | --- | --- |
| 1 Approval capture | Annotation guideline, approval schema/store, review UI, immutable image/mask snapshots, supersede/withdraw support. | An edited ROI can be approved, reloaded, and reproduced; ordinary autosave, undo, canceled edits, and stale results never create or modify an approval. |
| 2 Geometry and contracts | Strict source-grid exporter, seed-model job/result schemas, preprocessing, model-to-ROI adapter. | Oblique, flipped, anisotropic, multiframe, and padded fixtures round-trip correctly; missing geometry and incomplete imports fail explicitly. |
| 3 Model feasibility | Small PyTorch model, training configuration, simulated interactions, declared MPS backend. | Separately authorized runtime checks demonstrate finite forward/backward passes and learning on a tiny training fixture, without implicit fallback. Tiny-fixture fitting is not generalization evidence. |
| 4 Interactive integration | Persistent helper, signed prompts, previous-mask handling, cancellation, model/provenance display. | One seed produces a real editable ROI; corrections and undo work; switching series, editing geometry, closing windows, or replacing a checkpoint cannot publish stale results. |
| 5 Cohort evaluation | Versioned patient splits, learning curves, scripted and clinician-led correction evaluation. | Measurable benefit over current manual/image-guided tools, acceptable subgroup failures, and clinician-agreed accuracy thresholds established before promotion. |
| 6 Controlled retraining | Dataset snapshot builder, candidate training, evaluation report, explicit promotion and rollback. | A new approved cohort can produce a candidate without altering the active model; promotion is refused if required checks fail. |
| 7 Native deployment | Optional Core ML artifact and Swift runner. | Agreement and end-to-end performance justify replacing the MPS helper on supported Macs; otherwise retain the working helper. |

Suggested new code boundaries are `MetalSeedSegmentationCoordinator.swift`,
`MetalSegmentationApprovalStore.swift`, a small versioned job/result model, and a
`Scripts/seedseg/` package for dataset, preprocessing, network, training, inference,
and evaluation. Preserve existing helpers as independent paths. Keep runtime
dependencies pinned outside upstream submodules; do not patch vendor sources.

The first implementation change should be Phase 1. It collects useful approved
examples using today's manual/refinement tools before a trained model exists.
Phase 2 can then establish trustworthy geometry while those cases accumulate.

## Evaluation and Release Rules

Compare against the current seed/sphere plus image-guided refinement workflow and
manual correction, not just another neural network. Report one-seed results and
results after 1, 3, and 5 corrective clicks, then measure real clinician editing
time and acceptance. Do not score a model's unreviewed output as ground truth.

Report Dice, lesion-wise failures, surface Dice at a clinically chosen millimetre
tolerance, HD95, signed/absolute volume error, and crop truncation. Define empty
mask behavior for each metric. Use patient-level summaries and uncertainty
intervals, stratified by lesion size, protocol, scanner, and postoperative status
where represented. Include deliberate negative/misplaced seeds and review
disagreements. Repeated model selection uses validation, not repeated test-set
tuning; add external-site evaluation before claiming wider generalization.

Promotion requires a signed-off evaluation report, manifest/checkpoint integrity,
permission checks, no unexplained accuracy regression, and a retained rollback
model. New snapshots and checkpoints never activate silently. All segmentations
remain clinician-reviewed research/assistive results until the intended clinical
use has its own appropriate validation and governance.

During implementation, use read-only source/schema inspection within current
repository rules. GPU/operator benchmarks, training, Core ML conversion, and UI
runtime checks are future, separately authorized validation activities. Never run
project or dependency builds. This plan does not claim those checks have passed.
