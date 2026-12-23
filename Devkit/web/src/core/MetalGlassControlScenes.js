import { MetalGlassInputs, MetalGlassRim, MetalGlassScene, MetalGlassElement, MetalGlassForeground } from './MetalGlassModel.js';

export class MetalGlassControlScenes {
    static names = Object.freeze(["large_dark_key", "large_dark_nonkey", "large_light_key", "large_light_nonkey", "lens", "regular_dark_key", "regular_dark_nonkey", "regular_light_key", "regular_light_nonkey", "xl_dark_key", "xl_dark_nonkey", "xl_light_key", "xl_light_nonkey"]);

    static scene(name) {
        switch (name) {
            case 'large_dark_key': return largeDarkKey();
            case 'large_dark_nonkey': return largeDarkNonkey();
            case 'large_light_key': return largeLightKey();
            case 'large_light_nonkey': return largeLightNonkey();
            case 'lens': return lens();
            case 'regular_dark_key': return regularDarkKey();
            case 'regular_dark_nonkey': return regularDarkNonkey();
            case 'regular_light_key': return regularLightKey();
            case 'regular_light_nonkey': return regularLightNonkey();
            case 'xl_dark_key': return xlDarkKey();
            case 'xl_dark_nonkey': return xlDarkNonkey();
            case 'xl_light_key': return xlLightKey();
            case 'xl_light_nonkey': return xlLightNonkey();
            default: return null;
        }
    }
}

function largeDarkKey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 9.799999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.125], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 0.5], ["BleedDarkenBlend", 0], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 9.799999999999999], ["BleedOpacity", 0], ["BlurDistance0", -14], ["BlurDistance1", -1], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0.8999999761581421], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0.5], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.308310866355896], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.125], ["FaceColorMatrixMaxLuma", 0.6000000238418579], ["FaceColorMatrixMaxLumaSDR", 0.6000000238418579], ["FaceColorMatrixSaturation", 1.2999999523162842], ["FaceColorMatrixWhite", 1.125], ["FaceOpacity", 1], ["InnerRefractionAmount", -14], ["InnerRefractionHeight", 7], ["KeyFillHighlightAmount", 0.4], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.25], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 1.3089969389957472], ["KeyFillHighlightSpreadSDR", 1.3089969389957472], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 16], ["OuterRefractionHeight", 16], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0.6000000238418579], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.05999999865889549], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.03999999910593033], ["ShadowRadius", 4], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [0, 0, 0, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_large_3seg_dark_key", [141.5, 28], 2, 0.5, 16, 10,
        [new MetalGlassElement([0, 0, 141.5, 28], 14, true, 0)], inputs, rim);
    return s;
}

function largeDarkNonkey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 9.799999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.125], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 0.5], ["BleedDarkenBlend", 0], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 9.799999999999999], ["BleedOpacity", 0], ["BlurDistance0", 0], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0.8999999761581421], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0.4000000059604645], ["BlurOpacity1", 0.4000000059604645], ["BlurOpacity2", 1], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.308310866355896], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.07999999821186066], ["FaceColorMatrixMaxLuma", 0.6000000238418579], ["FaceColorMatrixMaxLumaSDR", 0.6000000238418579], ["FaceColorMatrixSaturation", 1.2999999523162842], ["FaceColorMatrixWhite", 1.125], ["FaceOpacity", 1], ["InnerRefractionAmount", -14], ["InnerRefractionHeight", 7], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.1875], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 2.0943951023931953], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 1], ["SDRGradientDistance1", 1], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0], ["ShadowRadius", 0], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [0, 0, 0, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 0;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 0];
    rim.fillColor = [1, 1, 1, 0];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_large_3seg_dark_nonkey", [141.5, 28], 2, 0.5, 0.5, 10,
        [new MetalGlassElement([0, 0, 141.5, 28], 14, true, 0)], inputs, rim);
    return s;
}

function largeLightKey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 9.799999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.8999999761581421], ["BleedColorMatrixSaturation", 1.2000000476837158], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 9.799999999999999], ["BleedOpacity", 0], ["BlurDistance0", -14], ["BlurDistance1", -1], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0.8999999761581421], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0.5], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.0696101188659668], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.4000000059604645], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 0.9399999976158142], ["FaceColorMatrixSaturation", 1.2000000476837158], ["FaceColorMatrixWhite", 1.0299999713897705], ["FaceOpacity", 1], ["InnerRefractionAmount", -14], ["InnerRefractionHeight", 7], ["KeyFillHighlightAmount", 0.4], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.25], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 1.6755160819145565], ["KeyFillHighlightSpreadSDR", 1.8500490071139892], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 16], ["OuterRefractionHeight", 16], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0.6000000238418579], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.05999999865889549], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.03999999910593033], ["ShadowRadius", 4], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [1, 1, 1, 0.20000000298023224]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_large_3seg_light_key", [141.5, 28], 2, 0.5, 16, 10,
        [new MetalGlassElement([0, 0, 141.5, 28], 14, true, 0)], inputs, rim);
    return s;
}

function largeLightNonkey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 9.799999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.8999999761581421], ["BleedColorMatrixSaturation", 1.2000000476837158], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 9.799999999999999], ["BleedOpacity", 0], ["BlurDistance0", 0], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0.8999999761581421], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0.4000000059604645], ["BlurOpacity1", 0.4000000059604645], ["BlurOpacity2", 1], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.4000000059604645], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 0.9399999976158142], ["FaceColorMatrixSaturation", 1.2000000476837158], ["FaceColorMatrixWhite", 0.9599999785423279], ["FaceOpacity", 1], ["InnerRefractionAmount", -14], ["InnerRefractionHeight", 7], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.1875], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 2.0943951023931953], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 1], ["SDRGradientDistance1", 1], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0], ["ShadowRadius", 0], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [1, 1, 1, 0.20000000298023224]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 0;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 0];
    rim.fillColor = [1, 1, 1, 0];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_large_3seg_light_nonkey", [141.5, 28], 2, 0.5, 0.5, 10,
        [new MetalGlassElement([0, 0, 141.5, 28], 14, true, 0)], inputs, rim);
    return s;
}

function lens() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 0], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 0], ["BleedOpacity", 0], ["BlurDistance0", -10], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 0], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0], ["BlurOpacity3", 0], ["BlurRadius", 0], ["FaceColorMatrixBlack", 0], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 1], ["FaceColorMatrixSaturation", 1], ["FaceColorMatrixWhite", 1], ["FaceOpacity", 1], ["InnerRefractionAmount", -6.6], ["InnerRefractionHeight", 4.4], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.3], ["KeyFillHighlightEffectOffset", -1], ["KeyFillHighlightHeight", 1], ["KeyFillHighlightSpread", 1.5707963267948966], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 3], ["RingShadowMask", 0], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.10000000149011612], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 11], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.0010000000474974513], ["ShadowRadius", 8], ["ShadowVibrancyContribution", 0]]), new Map([["BleedColorMatrixFillColor", [0, 0, 0, 0]], ["FaceColorMatrixFillColor", [1, 1, 1, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 1]]]), [0, 7]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("lens", [60, 44], 2, 1, 1, 8,
        [new MetalGlassElement([0, 0, 60, 44], 22, true, 0)], inputs, rim);
    const f = new MetalGlassForeground();
    f.refractionAmount = 0;
    f.refractionHeight = 0;
    f.refractionOffset = 0;
    f.aberrationAmount = 2.3157894611358643;
    f.aberrationHeight = 0;
    f.aberrationOffset = 24.44444465637207;
    f.aberrationAngle = -0.2617993877991494;
    f.edgeStart = -8.800000190734863;
    f.edgeEnd = 0;
    f.edgeOpacityStart = 1;
    f.edgeOpacityEnd = 0;
    s.foreground = f;
    return s;
}

function regularDarkKey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 8.399999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.125], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 0.5], ["BleedDarkenBlend", 0], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 8.399999999999999], ["BleedOpacity", 0], ["BlurDistance0", -12], ["BlurDistance1", -1], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0.8999999761581421], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0.5], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.308310866355896], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.125], ["FaceColorMatrixMaxLuma", 0.6000000238418579], ["FaceColorMatrixMaxLumaSDR", 0.6000000238418579], ["FaceColorMatrixSaturation", 1.2999999523162842], ["FaceColorMatrixWhite", 1.125], ["FaceOpacity", 1], ["InnerRefractionAmount", -12], ["InnerRefractionHeight", 6], ["KeyFillHighlightAmount", 0.4], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.25], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 1.3089969389957472], ["KeyFillHighlightSpreadSDR", 1.3089969389957472], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 16], ["OuterRefractionHeight", 16], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0.6000000238418579], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.05999999865889549], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.03999999910593033], ["ShadowRadius", 4], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [0, 0, 0, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_regular_3seg_dark_key", [135.5, 24], 2, 0.5, 16, 4,
        [new MetalGlassElement([0, 0, 135.5, 24], 12, true, 0)], inputs, rim);
    return s;
}

function regularDarkNonkey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 8.399999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.125], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 0.5], ["BleedDarkenBlend", 0], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 8.399999999999999], ["BleedOpacity", 0], ["BlurDistance0", 0], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0.8999999761581421], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0.4000000059604645], ["BlurOpacity1", 0.4000000059604645], ["BlurOpacity2", 1], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.308310866355896], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.07999999821186066], ["FaceColorMatrixMaxLuma", 0.6000000238418579], ["FaceColorMatrixMaxLumaSDR", 0.6000000238418579], ["FaceColorMatrixSaturation", 1.2999999523162842], ["FaceColorMatrixWhite", 1.125], ["FaceOpacity", 1], ["InnerRefractionAmount", -12], ["InnerRefractionHeight", 6], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.1875], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 2.0943951023931953], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 1], ["SDRGradientDistance1", 1], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0], ["ShadowRadius", 0], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [0, 0, 0, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 0;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 0];
    rim.fillColor = [1, 1, 1, 0];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_regular_3seg_dark_nonkey", [135.5, 24], 2, 0.5, 0.5, 4,
        [new MetalGlassElement([0, 0, 135.5, 24], 12, true, 0)], inputs, rim);
    return s;
}

function regularLightKey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 8.399999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.8999999761581421], ["BleedColorMatrixSaturation", 1.2000000476837158], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 8.399999999999999], ["BleedOpacity", 0], ["BlurDistance0", -12], ["BlurDistance1", -1], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0.8999999761581421], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0.5], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.0696101188659668], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.4000000059604645], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 0.9399999976158142], ["FaceColorMatrixSaturation", 1.2000000476837158], ["FaceColorMatrixWhite", 1.0299999713897705], ["FaceOpacity", 1], ["InnerRefractionAmount", -12], ["InnerRefractionHeight", 6], ["KeyFillHighlightAmount", 0.4], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.25], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 1.6755160819145565], ["KeyFillHighlightSpreadSDR", 1.8500490071139892], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 16], ["OuterRefractionHeight", 16], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0.6000000238418579], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.05999999865889549], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.03999999910593033], ["ShadowRadius", 4], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [1, 1, 1, 0.20000000298023224]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_regular_3seg_light_key", [135.5, 24], 2, 0.5, 16, 4,
        [new MetalGlassElement([0, 0, 135.5, 24], 12, true, 0)], inputs, rim);
    return s;
}

function regularLightNonkey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 8.399999999999999], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.8999999761581421], ["BleedColorMatrixSaturation", 1.2000000476837158], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 8.399999999999999], ["BleedOpacity", 0], ["BlurDistance0", 0], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0.8999999761581421], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0.4000000059604645], ["BlurOpacity1", 0.4000000059604645], ["BlurOpacity2", 1], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.4000000059604645], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 0.9399999976158142], ["FaceColorMatrixSaturation", 1.2000000476837158], ["FaceColorMatrixWhite", 0.9599999785423279], ["FaceOpacity", 1], ["InnerRefractionAmount", -12], ["InnerRefractionHeight", 6], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.1875], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 2.0943951023931953], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 1], ["SDRGradientDistance1", 1], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0], ["ShadowRadius", 0], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [1, 1, 1, 0.20000000298023224]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 0;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 0];
    rim.fillColor = [1, 1, 1, 0];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_regular_3seg_light_nonkey", [135.5, 24], 2, 0.5, 0.5, 4,
        [new MetalGlassElement([0, 0, 135.5, 24], 12, true, 0)], inputs, rim);
    return s;
}

function xlDarkKey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 12.6], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.125], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 0.5], ["BleedDarkenBlend", 0], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 12.6], ["BleedOpacity", 0], ["BlurDistance0", -18], ["BlurDistance1", -1], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0.8999999761581421], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0.5], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.308310866355896], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.125], ["FaceColorMatrixMaxLuma", 0.6000000238418579], ["FaceColorMatrixMaxLumaSDR", 0.6000000238418579], ["FaceColorMatrixSaturation", 1.2999999523162842], ["FaceColorMatrixWhite", 1.125], ["FaceOpacity", 1], ["InnerRefractionAmount", -18], ["InnerRefractionHeight", 9], ["KeyFillHighlightAmount", 0.4], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.25], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 1.3089969389957472], ["KeyFillHighlightSpreadSDR", 1.3089969389957472], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 16], ["OuterRefractionHeight", 16], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0.6000000238418579], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.05999999865889549], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.03999999910593033], ["ShadowRadius", 4], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [0, 0, 0, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_xl_3seg_dark_key", [151.5, 36], 2, 0.5, 16, 10,
        [new MetalGlassElement([0, 0, 151.5, 36], 18, true, 0)], inputs, rim);
    return s;
}

function xlDarkNonkey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 12.6], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.125], ["BleedColorMatrixSaturation", 1], ["BleedColorMatrixWhite", 0.5], ["BleedDarkenBlend", 0], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 12.6], ["BleedOpacity", 0], ["BlurDistance0", 0], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0.8999999761581421], ["BlurFillLightenOpacity", 0], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0.4000000059604645], ["BlurOpacity1", 0.4000000059604645], ["BlurOpacity2", 1], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.308310866355896], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.07999999821186066], ["FaceColorMatrixMaxLuma", 0.6000000238418579], ["FaceColorMatrixMaxLumaSDR", 0.6000000238418579], ["FaceColorMatrixSaturation", 1.2999999523162842], ["FaceColorMatrixWhite", 1.125], ["FaceOpacity", 1], ["InnerRefractionAmount", -18], ["InnerRefractionHeight", 9], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.1875], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 2.0943951023931953], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 1], ["SDRGradientDistance1", 1], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0], ["ShadowRadius", 0], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [0, 0, 0, 0]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 0;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 0];
    rim.fillColor = [1, 1, 1, 0];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_xl_3seg_dark_nonkey", [151.5, 36], 2, 0.5, 0.5, 10,
        [new MetalGlassElement([0, 0, 151.5, 36], 18, true, 0)], inputs, rim);
    return s;
}

function xlLightKey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 12.6], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.8999999761581421], ["BleedColorMatrixSaturation", 1.2000000476837158], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 12.6], ["BleedOpacity", 0], ["BlurDistance0", -18], ["BlurDistance1", -1], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0.8999999761581421], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0], ["BlurOpacity1", 0], ["BlurOpacity2", 0.5], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1.0696101188659668], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.4000000059604645], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 0.9399999976158142], ["FaceColorMatrixSaturation", 1.2000000476837158], ["FaceColorMatrixWhite", 1.0299999713897705], ["FaceOpacity", 1], ["InnerRefractionAmount", -18], ["InnerRefractionHeight", 9], ["KeyFillHighlightAmount", 0.4], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.25], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 1.6755160819145565], ["KeyFillHighlightSpreadSDR", 1.8500490071139892], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 16], ["OuterRefractionHeight", 16], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0.6000000238418579], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0.05999999865889549], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 0], ["SDRGradientDistance1", 0], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0.03999999910593033], ["ShadowRadius", 4], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [1, 1, 1, 0.20000000298023224]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 1;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 1];
    rim.fillColor = [1, 1, 1, 1];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_xl_3seg_light_key", [151.5, 36], 2, 0.5, 16, 10,
        [new MetalGlassElement([0, 0, 151.5, 36], 18, true, 0)], inputs, rim);
    return s;
}

function xlLightNonkey() {
    const inputs = new MetalGlassInputs(new Map([["BleedAmount", 12.6], ["BleedBlurRadius", 0], ["BleedColorMatrixBlack", 0.8999999761581421], ["BleedColorMatrixSaturation", 1.2000000476837158], ["BleedColorMatrixWhite", 1], ["BleedDarkenBlend", 1], ["BleedDistance0", 1], ["BleedDistance1", 0], ["BleedHeight", 12.6], ["BleedOpacity", 0], ["BlurDistance0", 0], ["BlurDistance1", 0], ["BlurDistance2", 0], ["BlurDistance3", 0], ["BlurFillBlurRadius", 8], ["BlurFillDarkenOpacity", 0], ["BlurFillLightenOpacity", 0.8999999761581421], ["BlurFillNormalOpacity", 0.5], ["BlurOpacity0", 0.4000000059604645], ["BlurOpacity1", 0.4000000059604645], ["BlurOpacity2", 1], ["BlurOpacity3", 1], ["BlurRadius", 5], ["Clamp", 1], ["ClampPreserveHue", 0], ["FaceColorMatrixBlack", 0.4000000059604645], ["FaceColorMatrixMaxLuma", 1], ["FaceColorMatrixMaxLumaSDR", 0.9399999976158142], ["FaceColorMatrixSaturation", 1.2000000476837158], ["FaceColorMatrixWhite", 0.9599999785423279], ["FaceOpacity", 1], ["InnerRefractionAmount", -18], ["InnerRefractionHeight", 9], ["KeyFillHighlightAmount", 0.5], ["KeyFillHighlightAngle", 1.5707963267948966], ["KeyFillHighlightColorBias", -0.1875], ["KeyFillHighlightEffectOffset", -0.5], ["KeyFillHighlightHeight", 0.5], ["KeyFillHighlightSpread", 2.0943951023931953], ["KeyFillHighlightSpreadSDR", 2.0943951023931953], ["MaxHeadroom", 9999], ["OuterRefractionAmount", 0], ["OuterRefractionHeight", 0], ["RefractionDistance0", -1], ["RefractionDistance1", 0], ["RefractionOpacity", 0], ["RingShadowBlurRadius", 5], ["RingShadowMask", 1], ["RingShadowOffset", 8], ["RingShadowOpacity", 0], ["RingShadowStrokeWidth", 4], ["SDRGradientDistance0", 1], ["SDRGradientDistance1", 1], ["SDRHoldingToneEnabled", 0], ["SDRHoldingToneWhite", 1], ["SDRShadowOpacity", 0], ["ShadowAmount", 0], ["ShadowBlurRadius", 0], ["ShadowColorMatrixBlack", 0], ["ShadowColorMatrixSaturation", 1], ["ShadowColorMatrixWhite", 1], ["ShadowDistanceOffset", 0], ["ShadowHeight", 0], ["ShadowOpacity", 0], ["ShadowRadius", 0], ["ShadowVibrancyContribution", 0]]), new Map([["FaceColorMatrixFillColor", [1, 1, 1, 0.20000000298023224]], ["ShadowColorMatrixFillColor", [0, 0, 0, 0.30000001192092896]]]), [0, 8]);
    const rim = new MetalGlassRim();
    rim.keyAngle = 0;
    rim.fillAngle = 3.141592653589793;
    rim.keySpread = 1.3962634015954636;
    rim.fillSpread = 1.3962634015954636;
    rim.keyHeight = 1;
    rim.fillHeight = 1;
    rim.keyAmount = 0.5;
    rim.fillAmount = 0.5;
    rim.curvature = 0.75;
    rim.diffuseAmountScale = 0.15000000596046448;
    rim.diffuseHeightScale = 8;
    rim.diffuseSpreadScale = 0.6499999761581421;
    rim.opacity = 0;
    rim.clamp = 1;
    rim.keyColor = [1, 1, 1, 0];
    rim.fillColor = [1, 1, 1, 0];
    rim.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471, -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
    rim.backdropAware = false;
    const s = new MetalGlassScene("segmented_toolbar_xl_3seg_light_nonkey", [151.5, 36], 2, 0.5, 0.5, 10,
        [new MetalGlassElement([0, 0, 151.5, 36], 18, true, 0)], inputs, rim);
    return s;
}
