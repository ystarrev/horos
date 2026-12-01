# Constrained Global ROI Surface Relaxation

ROI boundary editing keeps manual anchors at their patient-space positions and
fits the intervening implicit surface after anchor placement, deletion, or drag
release. Image-guided refinement is explicit-only: Option-Command-R or the
"Refine ROI from Image" menu action. Anchor gestures do not queue that solver,
including drag previews and release-time work. Closely spaced manual anchors can
describe abrupt curvature rather than being averaged into a smooth corner.

## Manual Surface Fit

Authoring edits use one coupled compact Wendland C2 radial-basis fit of a scalar
implicit function. They do not inverse-warp the old voxel mask. The former
inverse-distance displacement blend could reverse the coordinate mapping near
manual and zero-displacement automatic handles, producing pockets and hooks that
denser contour sampling exposed rather than repaired.

Each manual point supplies a zero boundary value and two short inside/outside
samples along its reference normal. The normal stencil shortens with manual-point
spacing. A Cholesky solve fits all equations simultaneously and verifies their
residuals; singular/conflicting constraints fail instead of falling back to the
old displacement kernel. Automatic handles are not hard fit constraints and are
projected onto the edited implicit surface for display.

A cached positive scale derived from an approximate 26-neighbour chamfer distance
puts voxel probability residuals into approximately millimetre units. The original
trilinear probability still determines the baseline sign and exact zero set.
This is not an exact signed-distance transform or a topology/accuracy guarantee.
The corrected implicit value is converted back to probability units for the
existing image-guided solver. No patient-space coordinate map is folded or copied.

The metric cache holds at most three immutable source fields under a lock. Metric
samples and fitted coefficients are derived data, excluded from authoring JSON;
the existing persisted fields, editing history, and autosave transaction rules
remain. Compact supports also contribute to conservative crop/export bounds.

## Processing Sequence

1. A drag starts from an immutable authoring snapshot and its original anchor
   index. Every mouse update derives from that snapshot. Manual editing, undo,
   volume measurement, and autosave do not launch image-guided refinement.
2. Only on explicit request, image-guided refinement uses intensity-dependent graph
   weights. It no longer searches
   for eight nearby image edges and turns them into hard, unapproved landmarks;
   those noisy hard constraints could bake new bumps into each accepted mask.
   Automatic scaffold handles are not hard boundary pins. The current authored
   field supplies the prior, never unvalidated scratch probabilities.
3. Each manual anchor contributes its actual trilinear boundary equation
   `sum(w_j * p_j) = 0.5`. Initial projection preserves separate, overlapping
   subvoxel equations; anchors are not rounded, merged, moved, or spread apart.
   The complete interpolation support is then frozen to the validated reference
   bytes throughout all subsequent steps. Analytic/manual surfaces use a soft
   initial raster instead of a binary raster that can lose subvoxel landmarks.
4. Each command attempts up to six small iterations within a same-label
   graph-distance band approximately one millimetre/one grid cell wide. Each
   iteration uses four under-relaxed walker sweeps and two short GPU fairing steps.
   Deep interior, distant exterior, invalid samples and anchor supports stay fixed.
5. A free sample changes by at most `0.03` probability units per iteration and
   `0.12` over a command, plus byte-rounding error. Four trial scales (1, 1/2,
   1/4, 1/8) backtrack unsafe proposals. Volume may change at most 2% per accepted
   step and 5% per command relative to the sampled reference, not a delayed UI
   estimate. Those probability bounds are not millimetre-displacement guarantees.
6. Every accepted quantized step must decrease image-weighted graph energy plus
   a reference-field fidelity penalty. Connectivity cleanup retains components
   overlapping the input foreground, rather than only the centre component.
   Newly isolated foreground returns to the last accepted probability, not hard
   zero; breaking a previously accepted connection rejects that trial.
7. Each step and the final field pass the strict manual-boundary tolerance of
   `2/255` before publication. A real
   foreground/background crossing must also exist within a quarter voxel on
   either side of each manual point; a flat half-probability plateau is rejected.
   If no safe improving step exists, the command leaves the original ROI,
   undo history and autosave state unchanged and reports that in the status bar.
8. Each accepted pass delivers an immutable field/volume snapshot to the MPR
   contour overlays. Rejected trial steps are never displayed. Preview delivery
   gives AppKit a frame opportunity at roughly 30 Hz, with pass numbers in the
   status bar. A slower solver naturally updates less often; there is no catch-up
   animation after completion.

Live pass snapshots are drawing-only. The committed ROI store, autosave payload,
training revision, correction history and undo stack do not change during these
previews. The final accepted result is committed once as one undoable action.
Failure/cancellation discards the preview and restores the committed display.
Manual edits, edit/undo cycles, patient-context changes, or closing the viewer
invalidate pending previews. Request-scoped clearing cannot erase a newer job's
preview; committed edits also make an old preview ineligible for drawing.

## Energy and Density Adaptation

The free variable is the implicit probability field `p`. The quadratic terms are:

```text
E = membraneWeight/2 * sum_edges c_ij * (p_i - p_j)^2
  + bendingWeight/2 * sum_nodes q_i * (L p)_i^2
  + fidelityWeight/2 * sum_nodes (1 + 8*(1-q_i)) * (p_i - imageFit_i)^2
  + weak Huber-limited volume-change penalty

c_ij = harmonicMean(q_i, q_j) * (0.25 + 0.75 * imageEdgeWeight_ij)
```

`L` is the symmetric valid-neighbor graph Laplacian. The first GPU pass computes
`Q L p`; the second applies the bending gradient `L Q L p` and the other terms.
This is implicit-field membrane and bending regularization, not exact mesh
curvature-squared integration, convexification, or a guarantee of tumour accuracy.
The image-edge term remains active; manual boundary equations have higher priority.

Away from dense manual anchors, `q = 1`. Near anchors separated by less than the
larger of 4 mm or four grid spacings, `q` decreases smoothly toward a floor of `0.03`.
Membrane and bending strengths decrease there and image-fit fidelity increases.
During image refinement the manual interpolation supports are fixed instead of
adding hard tangent/normal patches. Manual positions themselves are never relaxed.

Conservative fairing strengths are membrane `0.12`, bending `0.02`, and
image-fit fidelity `0.25`. Spatial operators scale by `1/h^2` and `1/h^4`
respectively. Two Jacobi steps use a maximum time step of `0.04`, reduced for
stability on finer grids. Walker relaxation is `0.5` with prior weight `2.0`.
The final acceptance energy is the walker graph energy plus a `2.0`
reference fidelity term; the fairing energy above generates proposals but does
not permit acceptance of a step that increases that image-boundary objective.
The volume target comes from the sampled input field, not a delayed UI estimate.

These are engineering defaults requiring runtime assessment on representative
ROIs. Their purpose is to discourage unsupported protrusions without moving
trusted points, erasing legitimate concavities, or prescribing a spherical shape.
Features below the field's sampling resolution cannot be inferred from anchors
alone; unsatisfied boundary constraints reject the candidate rather than relaxing
or silently merging the anchors.

## State and GPU Safety

- Gestures retain their authoring snapshot and stable anchor ordering. Gesture-triggered
  image-guided callbacks and the delayed preview scheduler are removed.
  Release commits the authored edit without scheduling an image-guided solve.
- Validated final results use manual positions as their baseline correspondences.
  They are not deformed again to chase byte-quantization error. Real subsequent
  edits trigger the coupled scalar fit; manual target positions stay fixed.
- Membrane/bending updates use separate current/next buffers. Biharmonic terms
  couple same-parity samples and therefore cannot use in-place red/black updates.
  Every dependent dispatch has an explicit device-visible barrier.
- Scratch buffers, argument tables, allocators, and residency state are reused
  per ROI workspace. The existing ROI lock covers GPU work and CPU projections.
  It is released before waiting for a main-thread contour preview, then reacquired
  and its solution generation checked before the solver touches that workspace
  again. Main-thread drawing never waits for the preview acknowledgement.
- Superseded queued requests are skipped. Publication checks request generation
  and ROI content revision, including edit/undo cycles but excluding delayed
  volume estimates. An explicit result also cannot overwrite a provisional edit
  that began while it was running. Every command initializes from the current
  authored surface; cached field bytes cannot hide manual edits on top of a mask.
- Delayed autosave and close-time flush use the committed snapshot while a gesture
  is active, not its transient preview. Normal final-edit persistence remains.
- Training approval is unavailable while definitive relaxation is pending.
  Historical approved bundles are never rewritten by this refinement change.

## Validation

The refinement entrypoint now has only its optional accepted-pass callback.
Legacy solver-preview/warm-start flags, write-only candidate tracking, unused
hard-seed helpers, and store-mutating automatic/interactive refinement methods
have been removed. Live previews still operate only on drawing snapshots.
Image preparation caches, reusable GPU workspaces and their generation checks
remain. This cleanup does not change solver constants, numerical gates, manual
editing, final-only undo/autosave, or training approval behavior.

Contours use a conforming nonuniform sampling grid containing the projected manual
anchor coordinates and local subvoxel samples on either side. Sampling does not
force field values to zero: a nearby off-plane marker must not change the slice's
actual contour. Edge crossings are bracketed against the actual implicit field to
subpixel accuracy. Ambiguous marching-squares cells use the sampled centre and
top-left signs together, preserving connectivity under inside/outside reversal.
The existing ROI-revision and slice-geometry contour cache remains in use.

`Scripts/test_roi_surface_relaxation.py` provides source contracts and small pure
Python reference problems for the energy gradient, spike relaxation, subvoxel
constraints, density adaptation, spacing-dependent stability, and gesture state.
`Scripts/test_roi_anchor_contours.py` adds synthetic checks for narrow anchor
corrections missed by uniform sampling, closely spaced anchors, nonlinear roots,
ambiguous connectivity, off-plane markers, and final quantization tolerance.
The coupled-surface reference tests reproduce a folded old displacement map and
check inward sphere edits, close manual points, oriented crossings in a synthetic
byte mask, exact baseline zero-set preservation, failed singular systems, cache
limits, and persistence exclusions.
The gentle-refinement tests reproduce anchor loss from centre-only cleanup and
check frozen interpolation supports, bounded updates, step halving, soft analytic
rasterization, satellite preservation, energy/volume gates, and no-op publication.
Live-refinement tests check accepted-only delivery, workspace lock yielding,
immutable drawing snapshots, UI pacing, stale revision/request rejection,
preview rollback, one final undo/save operation, and window-close cleanup.
Cleanup contracts check the explicit-only API, absence of obsolete helper paths,
and continued workspace, landmark, numerical-policy and persistence protections.
These checks do not compile or execute Swift/Metal or use patient images.

The explicit-refinement source contracts check that drop/move/delete gestures
have no solver callback chain, while the keyboard/menu action, background final
solve, undo/autosave publication, and training guards remain.

Runtime follow-up should assess close anchors defining a sharp concavity, repeated
anchor drops, long drags without image-guided work, explicit keyboard/menu
refinement, undo/redo while work is pending, image-edge retention, small lesions,
thin acquired slabs, and end-to-end latency.
Previously corrupted contours are not automatically repaired on load; return to a
known-good undo state or deliberately request refinement and inspect the result.
