"""Read-only contracts for planar slice uploads and volume reuse. No compiler or GPU work."""

from pathlib import Path
import re
import unittest


SOURCES = Path(__file__).resolve().parents[1] / "Horos/Sources/MetalViewer"
MODELS = (SOURCES / "MetalViewerModels.swift").read_text()
RENDERER = (SOURCES / "MetalViewerRenderer.swift").read_text()
SHADERS = (SOURCES / "MetalShaders.metal").read_text()
PREVIEW = (SOURCES / "MetalPreviewImageView.swift").read_text()


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


ALLOCATION = declaration(RENDERER, "static func makeImmediateStackSliceTextureEntry(")
FRAME = declaration(RENDERER, "final class MetalViewerRenderFrame")
FRAGMENT = declaration(SHADERS, "fragment float4 metalViewerFragment(")


class PlanarSliceTextureTests(unittest.TestCase):
    def test_dimension_predicates_accept_large_planar_images_but_not_invalid_sizes(self):
        constants = {name: int(value.replace("_", "")) for name, value in re.findall(
            r"static let (maximum[23]DTextureDimension) = ([\d_]+)", MODELS
        )}
        self.assertEqual(constants["maximum2DTextureDimension"], 16_384)
        self.assertEqual(constants["maximum3DTextureDimension"], 2_048)

        def supports(dimensions, **values):
            # Evaluate only the source's scalar comparisons, not Swift code.
            predicate = declaration(MODELS, f"static func supports{dimensions}DTexture(")
            predicate = predicate.split("{", 1)[1].rsplit("}", 1)[0]
            predicate = " ".join(predicate.replace("&&", " and ").split())
            self.assertRegex(predicate, r"^[A-Za-z0-9_ ><=]+$")
            return eval(predicate, {"__builtins__": {}}, constants | values)

        for width, height, expected in (
            (1, 1, True), (512, 512, True), (2_048, 2_048, True),
            (2_049, 1, True), (1, 2_049, True), (4_096, 3_072, True),
            (16_384, 16_384, True), (16_385, 1, False), (1, 16_385, False),
            (0, 512, False), (512, 0, False), (-1, 512, False),
            (512, -1, False), (2**63 - 1, 512, False),
        ):
            with self.subTest(width=width, height=height):
                self.assertEqual(supports(2, width=width, height=height), expected)
        self.assertTrue(supports(3, width=2_048, height=2_048, depth=1))
        self.assertFalse(supports(3, width=2_049, height=1, depth=1))
        self.assertFalse(supports(3, width=1, height=2_049, depth=1))

    def test_dimensions_and_payload_are_checked_before_allocating(self):
        allocation = ALLOCATION.index("device.makeTexture(descriptor: descriptor)")
        for guard in ("MetalTextureLimits.supports2DTexture(width: storedPixels.width, height: storedPixels.height)",
                      "storedPixels.data.count >= storedPixels.byteCount"):
            self.assertLess(ALLOCATION.index(guard), allocation)
        self.assertLess(ALLOCATION.index("descriptor.textureType = .type2D"), allocation)
        self.assertNotRegex(ALLOCATION, r"supports3DTexture|uses2DTexture|\.type3D")

    def test_upload_keeps_source_resolution_and_stored_integer_pixels(self):
        for value in ("descriptor.width = storedPixels.width", "descriptor.height = storedPixels.height",
                      "descriptor.pixelFormat = storedPixels.pixelFormat", "descriptor.depth = 1",
                      "descriptor.storageMode = .shared", "textureKind: storedPixels.textureKind",
                      "rescaleSlope: storedPixels.rescaleSlope", "rescaleIntercept: storedPixels.rescaleIntercept"):
            self.assertIn(value, ALLOCATION)
        self.assertNotRegex(ALLOCATION, r"r32Float|\[Float\]|rescaledValue|fImage|checkLoad|vImage")
        self.assertEqual(ALLOCATION.count("texture.replace("), 1)
        self.assertIn("MTLRegionMake2D(0, 0, storedPixels.width, storedPixels.height)", ALLOCATION)
        self.assertNotRegex(ALLOCATION, r"MTLRegionMake3D|bytesPerImage:|slice:")

    def test_initial_and_background_slice_uploads_share_the_2d_allocator(self):
        load = declaration(RENDERER, "private func loadSlice(at index:")
        self.assertIn("Self.makeImmediateStackSliceTextureEntry(", load)
        before_allocation = load.split("Self.makeImmediateStackSliceTextureEntry(", 1)[0]
        for check in ("stackDisplayUsesCorrectedBaseVolume() == false",
                      "stackDisplayUsesSharedVolumeTexture(for: pix, at: index) == false"):
            self.assertIn(check, before_allocation)
        prepare = declaration(MODELS, "private func prepare(pix:")
        self.assertIn("cached?.textureEntry ?? MetalViewerRenderer.makeImmediateStackSliceTextureEntry(", prepare)

    def test_display_still_prefers_existing_corrected_and_shared_3d_volumes(self):
        texture = declaration(RENDERER, "private func stackDisplayVolumeTexture()")
        order = [texture.index(marker) for marker in (
            "if stackDisplayUsesCorrectedBaseVolume()", "return baseVolumeTexture",
            "if stackDisplayUsesSharedVolumeTexture()", "return stackVolumeTextureEntry?.texture",
            "return currentImmediateStackSliceTextureEntry()?.texture",
        )]
        self.assertEqual(order, sorted(order))
        entry = declaration(RENDERER, "private func stackDisplayVolumeEntry()")
        self.assertLess(entry.index("return stackVolumeTextureEntry"),
                        entry.index("return currentImmediateStackSliceTextureEntry()"))
        eligible = declaration(RENDERER, "private func stackDisplayCanUseSharedVolumeTexture(for pix:")
        for check in ("overlayVolumeTexture == nil", "index < stackVolumeTextureEntry.dimensions.z",
                      "stackVolumeTextureEntry.substitutedSliceIndexes.contains(index) == false",
                      "stackVolumeTextureEntry.sourceRevisions[path] != revision",
                      "stackVolumeTextureEntry.dimensions.x == max(Int(pix.widthWithoutLoading()), 1)",
                      "stackVolumeTextureEntry.dimensions.y == max(Int(pix.heightWithoutLoading()), 1)"):
            self.assertIn(check, eligible)

    def test_frame_binds_retains_and_clears_both_extra_texture_slots(self):
        self.assertIn("fragmentDescriptor.maxTextureBindCount = 11", FRAME)
        bind = declaration(FRAME, "func setTextures(")
        self.assertIn("signedSlice: MTLTexture? = nil, unsignedSlice: MTLTexture? = nil", bind)
        self.assertIn("(textures + [signedSlice, unsignedSlice]).enumerated()", bind)
        self.assertIn("if let texture { retainResource(texture) }", bind)
        self.assertIn("texture?.gpuResourceID ?? MTLResourceID(), index: index", bind)
        self.assertIn("texture2d<int, access::read> signedBaseSliceTexture [[texture(9)]]", FRAGMENT)
        self.assertIn("texture2d<uint, access::read> unsignedBaseSliceTexture [[texture(10)]]", FRAGMENT)

    def test_print_display_and_raw_roi_pass_bind_matching_texture_types(self):
        for signature, count in (("func makePrintFrame(at index:", 1), ("func draw(in view:", 2)):
            body = declaration(RENDERER, signature)
            with self.subTest(signature=signature):
                self.assertIn("let displayUses2DTexture = displayVolumeTexture.textureType == .type2D", body)
                self.assertIn("let signedDisplayVolumeTexture = displayUses2DTexture ? nil : signedDisplayTexture", body)
                self.assertIn("let unsignedDisplayVolumeTexture = displayUses2DTexture ? nil : unsignedDisplayTexture", body)
                self.assertIn("baseSliceTextureIs2D: displayUses2DTexture ? 1 : 0", body)
                self.assertEqual(body.count("signedSlice: displayUses2DTexture ? signedDisplayTexture : nil"), count)
                self.assertEqual(body.count("unsignedSlice: displayUses2DTexture ? unsignedDisplayTexture : nil"), count)

    def test_swift_and_shader_uniform_fields_stay_in_the_same_order(self):
        swift = declaration(RENDERER, "private struct MetalUniforms")
        metal = declaration(SHADERS, "struct MetalUniforms")
        swift_fields = re.findall(r"\bvar (\w+):", swift)
        metal_fields = re.findall(r"\b\w+ (\w+);", metal)
        self.assertEqual(swift_fields, metal_fields)
        self.assertEqual(swift_fields[-2:], ["baseSliceTextureIs2D", "roiWindowTarget"])
        self.assertNotIn("baseVolumePadding", swift + metal)

    def test_planar_slice_sampler_keeps_signedness_rescaling_and_interpolation(self):
        sample = declaration(SHADERS, "static inline float metalViewerSampleStoredSlice(")
        read = declaration(SHADERS, "static inline float metalViewerReadStoredSlice(")
        self.assertIn("texture2d<T, access::read> storedTexture", sample)
        self.assertIn("metalViewerRescaleStoredVolumeValue(float(storedTexture.read(position).r), uniforms)", read)
        for statement in ("kMetalViewerInterpolationNearest", "kMetalViewerInterpolationLanczos",
                          "metalViewerLanczosWeight", "clamp(weightedValue / totalWeight, minimumSample, maximumSample)",
                          "mix(mix(v00, v10, fraction.x), mix(v01, v11, fraction.x), fraction.y)"):
            self.assertIn(statement, sample)
        raw_output = FRAGMENT.index("if (uniforms.roiWindowTarget == 1u)")
        for encoding, name in ((2, "signed"), (3, "unsigned")):
            self.assertLess(FRAGMENT.index(f"uniforms.baseSliceTextureIs2D != 0 && uniforms.baseVolumeTextureKind == {encoding}u"), raw_output)
            self.assertIn(f"{name}BaseSliceTexture, in.texCoord, uniforms.imageInterpolationMode, uniforms", FRAGMENT)
        self.assertLess(raw_output, FRAGMENT.index("const float baseMinValue"))

    def test_preview_checks_limits_and_volume_readback_rejects_2d_entries(self):
        preview = declaration(PREVIEW, "private func texture(width:")
        self.assertLess(preview.index("MetalTextureLimits.supports2DTexture(width: width, height: height)"),
                        preview.index("deviceRef.makeTexture("))
        readback = declaration(MODELS, "func storedSlice(at index:")
        self.assertLess(readback.index("texture.textureType == .type3D"), readback.index("texture.getBytes"))
        load = declaration(RENDERER, "private func loadSlice(at index:")
        self.assertIn("currentSlicePixels == nil || stackDisplayVolumeTexture() == nil", load)
        self.assertIn("requestScrollSlice(at: index, reloadCurrent: true)", load)


if __name__ == "__main__":
    unittest.main()
