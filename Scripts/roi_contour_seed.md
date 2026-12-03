# Contour Plus Depth ROI

`New Contour + Depth ROI` enters the MPR drawing mode. Draw one closed outline in
any of the three views. The contour is the cross-section of an initial solid, not
a projection/silhouette. Set its depth with the numeric field/slider or drag a
span in either perpendicular view. The two teal limit lines can also be dragged
individually. The limits always include the drawn sections with 0.5 mm padding.

Additional outlines may be drawn on parallel slices in the same view. A new
outline within 0.2 mm replaces that section; otherwise it adds a section, up to
16. The minus button removes the most recently drawn/replaced section. Scroll
between strokes to select slices. Enter or Create ROI commits; Escape or Cancel
discards the draft. The compact panel also provides rounded cap edges. Narrow
panes hide the slider/section count/removal button; numeric depth remains and
Delete removes the last contour.

## Geometry

The contour uses a captured canonical-patient plane basis. Stroke simplification
starts at 0.1 mm and increases only when necessary to limit the polygon to 512
vertices. Self-intersecting or degenerate polygons are rejected before use.
Two-dimensional signed polygon distances are sampled once per section. Between
parallel sections, their polygon-centroid positions and centered distance fields
are interpolated in physical depth. This follows section translation without
making two disjoint, offset profiles disappear between their drawing planes.
The centroid need not be inside a concavity: it is used for translation only,
not radial scaling. Outside the section range, the nearest profile is retained. A single
section therefore gives an extrusion, including its concavities.

The profile is intersected with the requested depth interval. Optional polynomial
smooth maximum rounds the cap edges without scaling concave contours about a
possibly exterior centroid. Its radius is bounded by the distance of the outermost
drawn sections from the end limits, keeping the specified cross-sections intact
apart from sampling/quantization. This is geometric initialization, not an
image-driven segmentation or a guarantee of correct anatomy/topology.

The canonical voxel crop contains all eight corners of the oriented extrusion
plus at least 2 mm/three voxels of padding. A lightweight preview starts at 1 mm
with a 200,000-voxel budget; the final result starts at 0.5 mm with a 1.5-million
voxel budget. Spacing increases only to meet the budget. Thin depths initially
use at least four samples; a budget that would leave fewer than two samples
through the depth is rejected. All outer faces are background. Field values use
continuous signed distances converted to byte probabilities, not a binary
threshold applied to the source MRI/CT.

## Interaction and Persistence

Depth updates are debounced on the existing serial ROI construction queue.
Generation, source/store identity, live-window ownership, and cancellation checks
prevent stale results from appearing or saving. Drawing/depth drags suppress
paging and magnification; ordinary paging between strokes remains available.
Preview construction does not mutate the ROI store, add undo entries, or autosave.
Canceling, changing the source/registration/pane, or closing the window invalidates
pending work. Create ROI performs a separate final-resolution build. Saved-ROI
undo/redo is disabled during the draft, so it cannot accidentally undo a different
ROI. The final volume is counted during rasterization instead of being rescanned
on the UI thread. Expensive distance-metric preparation runs outside the shared
cache lock.

The committed voxel field is the initial shape. It receives only 32 sparse
automatic handles: no traced vertex becomes a hard manual anchor. Subsequent
anchor edits and explicit image refinement use the existing editor. Creation is
one undo/autosave transaction with the existing DICOM SEG authoring payload; no
persistence schema changes are needed.

The previous three-way reconstruction, numerical fit, convex-hull fallback,
Euclid dependency, and their tests/documentation have been removed. No third-party
geometry library, runtime Python, or native reconstruction solver is required.

## Validation

`test_roi_contour_seed.py` contains source contracts and independent mathematical
references for extrusion, concavity, rounded caps, parallel-profile interpolation,
oblique coordinates, thin quantized fields, and asymmetric depth controls.
`test_roi_local_edits.py` continues to exercise the separate bounded editing path.
These checks do not build or execute Horos/Swift/Metal. Runtime checks still need
to cover first drawing, depth lines and text entry, extra parallel sections,
cancel/close during construction, one-step undo, reload, and subsequent anchor
edits/refinement. No automatic image-guided refinement is initiated.
