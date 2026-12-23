import Foundation

public enum LoomGlassLensFilterConfiguration {
    public static let renderOutset: CGFloat = 32

    private static let backgroundInputs: Set<String> = [
        "inputSourceSublayerName", "inputInnerRefractionAmount", "inputInnerRefractionHeight",
        "inputOuterRefractionAmount", "inputOuterRefractionHeight", "inputRefractionOpacity",
        "inputBlurRadius", "inputBlurOpacity0", "inputBlurOpacity1", "inputBlurOpacity2", "inputBlurOpacity3",
        "inputFaceOpacity", "inputFaceColorMatrixWhite", "inputFaceColorMatrixBlack", "inputFaceColorMatrixSaturation",
        "inputFaceColorMatrixFillColor", "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        "inputBleedOpacity", "inputShadowOffset", "inputShadowAmount", "inputShadowHeight", "inputShadowOpacity",
        "inputShadowColorMatrixFillColor", "inputShadowRadius", "inputRingShadowOffset", "inputRingShadowStrokeWidth",
        "inputRingShadowBlurRadius", "inputRingShadowOpacity", "inputKeyFillHighlightHeight", "inputKeyFillHighlightAngle",
        "inputKeyFillHighlightSpread", "inputKeyFillHighlightSpreadSDR", "inputKeyFillHighlightAmount",
        "inputKeyFillHighlightEffectOffset", "inputKeyFillHighlightColorBias",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
    ]
    private static let tuningBackgroundInputs: Set<String> = [
        "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        "inputRingShadowOffset", "inputRingShadowStrokeWidth", "inputRingShadowBlurRadius", "inputRingShadowOpacity",
        "inputKeyFillHighlightHeight", "inputKeyFillHighlightAngle", "inputKeyFillHighlightSpread",
        "inputKeyFillHighlightSpreadSDR", "inputKeyFillHighlightAmount", "inputKeyFillHighlightEffectOffset",
        "inputKeyFillHighlightColorBias",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
    ]
    public static let requiredBackgroundInputs = backgroundInputs.subtracting(tuningBackgroundInputs)
    public static let foregroundInputs: Set<String> = [
        "inputSourceSublayerName", "inputRefractionAmount", "inputRefractionHeight", "inputRefractionOffset",
        "inputAberrationAmount", "inputAberrationHeight", "inputAberrationOffset", "inputAberrationAngle",
        "inputEdgeStart", "inputEdgeEnd", "inputEdgeOpacityStart", "inputEdgeOpacityEnd",
    ]

    public static let highlightDefaults: [String: Double] = [
        "keyHeight": 1.0, "fillHeight": 1.0, "keyAngle": 0.0, "fillAngle": Double.pi,
        "keySpread": 1.396263401595464, "fillSpread": 1.396263401595464,
        "keyAmount": 0.5, "fillAmount": 0.5, "diffuseAmountScale": 0.15, "curvature": 0.75
    ]

    public static let backgroundZeroInputs: [String] = [
        "inputOuterRefractionAmount", "inputOuterRefractionHeight", "inputRefractionOpacity", "inputBlurRadius",
        "inputBlurOpacity0", "inputBlurOpacity1", "inputBlurOpacity2", "inputBlurOpacity3",
        "inputFaceColorMatrixBlack", "inputBleedOpacity", "inputShadowHeight",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity"
    ]

    public static let backgroundUnitInputs: [String] = [
        "inputFaceOpacity", "inputFaceColorMatrixWhite", "inputFaceColorMatrixSaturation",
        "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR"
    ]

    public static let backgroundDefaults: [String: Double] = [
        "inputShadowOpacity": 0.001, "inputShadowRadius": 8.0, "inputRingShadowOffset": 8.0,
        "inputRingShadowStrokeWidth": 4.0, "inputRingShadowBlurRadius": 3.0, "inputRingShadowOpacity": 0.1,
        "inputKeyFillHighlightHeight": 1.0, "inputKeyFillHighlightAngle": Double.pi / 2,
        "inputKeyFillHighlightSpread": Double.pi / 2, "inputKeyFillHighlightSpreadSDR": Double.pi * 2 / 3,
        "inputKeyFillHighlightAmount": 0.5, "inputKeyFillHighlightEffectOffset": -1.0,
        "inputKeyFillHighlightColorBias": -0.3
    ]

    public static let foregroundDefaults: [String: Double] = [
        "inputRefractionAmount": 0.0, "inputRefractionHeight": 0.0, "inputRefractionOffset": 0.0,
        "inputAberrationHeight": 0.0, "inputAberrationAngle": -Double.pi / 12,
        "inputEdgeEnd": 0.0, "inputEdgeOpacityStart": 1.0, "inputEdgeOpacityEnd": 0.0
    ]
}
