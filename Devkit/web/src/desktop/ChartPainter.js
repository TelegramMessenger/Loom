import { CGPoint, CGRect } from '../core/geometry.js';
import { ChartType } from '../core/ChartTypes.js';
import { ChartColors } from '../core/ChartColors.js';
import { ChartSeriesPaint, ChartAxisLabelLayout } from '../core/ChartPaint.js';
import { ChartValueAxes } from '../core/ChartValueAxes.js';
import { ChartAxisLayout } from '../core/ChartAxisLayout.js';
import { ChartHeaderLayout, ChartPreviewLayout, ChartSkeletonLayout } from '../core/ChartLayouts.js';
import { ChartPiePlot } from '../core/ChartPiePlot.js';
import { ChartPlotOverlay } from '../core/ChartPlotOverlay.js';
import { ChartTooltip, ChartTooltipDrawing, ChartTooltipLayout } from '../core/ChartTooltip.js';
import { ChartCurrencyIcon } from '../core/ChartCurrencyIcon.js';
import { ChartSkeletonGradient } from '../core/ChartSkeletonGradient.js';
import { ChartPreviewChrome } from '../core/ChartPreviewChrome.js';
import { ChartLegendChip } from '../core/ChartLegendChip.js';
import { Affine } from './Affine.js';
import { Gradient, Radii } from './Canvas.js';
import { Face, Ink, Palette } from './Theme.js';
import { Typesetter } from './Typesetter.js';
import { Painter } from './Painter.js';
import { PressFades } from './PressFades.js';
import { ChartState, ChartLegend, ChartPlane } from './Charts.js';
import { Align } from '../core/Style.js';
import { H, u32, bool, f32 } from './host.js';

function tinted(tint) { return Ink.init$rgb$_(tint.rgb, tint.alpha); }

export function install() {
    Object.assign(Painter.prototype, {
        tint(color) { return tinted(new ChartColors(this.palette.isDark)[color]); },

        ink$_$_(series, index) {
            return ChartColors.ink(series, index, this.palette.isDark, ref => this.palette.ink$_(ref), tinted);
        },

        label(text, size, weight, ink, tabular = false) {
            return this.type.line(text, new Face(Palette.system, size, Palette.weight(weight), tabular), ink);
        },

        put$_$_$x$y(block, c, x, y) {
            c.text(block, x, y, block.size.width, Align.start);
        },

        put$_$_$centered(block, c, bounds) {
            this.put$_$_$x$y(block, c, bounds.midX - block.size.width / 2, bounds.midY - block.size.height / 2);
        },

        trace(shape, c) {
            H.loom_path_begin();
            switch (shape.$) {
                case 'line': case 'polygon':
                    shape._0.forEach((p, i) => { if (i === 0) c.move(p.x, p.y); else c.line(p.x, p.y); });
                    if (shape.$ === 'polygon') H.loom_path_close();
                    break;
                case 'bars':
                    for (const r of shape._0) {
                        c.move(r.minX, r.minY);
                        c.line(r.maxX, r.minY);
                        c.line(r.maxX, r.maxY);
                        c.line(r.minX, r.maxY);
                        H.loom_path_close();
                    }
                    break;
            }
        },

        paint$_$_$_$highlighting(shape, plane, c, highlighting = false) {
            const ink = this.ink$_$_(plane.data.series[shape.seriesIndex], shape.seriesIndex).faded(c.alpha);
            const paint = new ChartSeriesPaint(plane.type, plane.weights[shape.seriesIndex], highlighting);
            const fillOpacity = paint.fillOpacity, underlay = shape.underlay;
            if (fillOpacity != null && underlay != null && underlay.$ === 'polygon' && underlay._0.length > 0) {
                const top = Math.min(...underlay._0.map(p => p.y));
                if (top < plane.size.height) {
                    this.trace(underlay, c);
                    H.loom_gradient(f32(180));
                    H.loom_gradient_stop(f32(0), u32(ink.faded(fillOpacity * ChartSeriesPaint.fillAlpha * (1 - Math.max(0, top) / plane.size.height)).packed));
                    H.loom_gradient_stop(f32(1), u32(ink.opaque(0).packed));
                    H.loom_path_fill(u32(ink.packed), bool(false));
                }
            }
            this.trace(shape.path, c);
            if (shape.path.$ === 'line') {
                const width = plane.isPreview ? ChartSeriesPaint.previewLineWidth(plane.type) : ChartSeriesPaint.lineWidth;
                H.loom_path_stroke(u32(ink.faded(paint.opacity).packed), f32(width * c.t.magnitude), u32(paint.isMitered ? 0 : 1), u32(paint.isMitered ? 0 : 1));
            } else {
                H.loom_path_fill(u32(ink.faded(paint.opacity).packed), bool(false));
            }
            const highlight = shape.highlight;
            if (highlight == null) return;
            this.trace(highlight, c);
            H.loom_path_fill(u32(ink.packed), bool(false));
        },

        chart$_$_$_(e, c, bounds) {
            const state = ChartState.of(e);
            if (!(bounds.width > 1 && bounds.height > 1)) return;
            const fading = state.fading(this.time, this.reducesMotion || PressFades.areInstant);
            if (fading === null) return this.chart$_$_$hovered$_$_(e, state, this.hovered, c, bounds);
            const old = c.clone(), now = c.clone();
            old.alpha *= 1 - fading.progress;
            now.alpha *= fading.progress;
            this.chart$_$_$hovered$_$_(e, fading.picture, null, old, bounds);
            this.chart$_$_$hovered$_$_(e, state, this.hovered, now, bounds);
            this.again(1.0 / 60);
        },

        chart$_$_$hovered$_$_(e, state, hovered, c, bounds) {
            const options = state.options;
            state.zoomOut = CGRect.zero;
            state.tooltip = null;
            if (options.error.length !== 0) {
                const text = this.type.line(options.error, new Face(Palette.system, 13, 400), this.palette.ink$_$_(null, 'secondary'), Math.max(1, bounds.width - 32));
                return this.put$_$_$centered(text, c, bounds);
            }
            if (options.loading) return this.skeleton(options, c, bounds);
            state.reducesMotion = this.reducesMotion;
            state.scale = Math.max(1, this.scale);
            const plot = state.frame(bounds.size, this.time), area = plot.area;
            const target = state.hover(hovered === e ? this.chartPointer : null, plot);
            if (state.isMoving) this.again(1.0 / 60);
            c.clipping(area.insetBy(-16, -1), new Radii(), clipped => {
                const inner = clipped.clone();
                inner.t = Affine.translation(area.minX, area.minY).then(inner.t);
                const highlighting = target != null && (plot.plane.type === ChartType.bars || plot.plane.type === ChartType.stackedBars);
                for (const shape of plot.shapes(target)) this.paint$_$_$_$highlighting(shape, plot.plane, inner, highlighting);
                if (plot.plane.type === ChartType.pie) this.pie(plot, state, inner);
            });
            if (plot.plane.type !== ChartType.pie) this.axes(plot, state, c);
            if (options.header) this.header(plot, state, c, bounds);
            if (target == null) return;
            if (plot.plane.type === ChartType.pie) {
                this.tooltip(plot, state, target, area.width / 4, c, bounds);
            } else {
                const overlay = plot.overlay(state, target);
                if (overlay !== null) {
                    this.marks(overlay, state, area, c);
                    this.tooltip(plot, state, target, area.minX + overlay.x, c, bounds);
                }
            }
        },

        pie(plot, state, c) {
            for (const slice of ChartPiePlot.pieces(plot.slices, plot.area.size, state.motion.piePop)) {
                const x = slice.center.x, y = slice.center.y, reach = slice.radius;
                const count = Math.max(1, Math.trunc(Math.ceil((slice.endAngle - slice.startAngle) / (Math.PI / 4)))), turn = (slice.endAngle - slice.startAngle) / count, k = 4 / 3 * Math.tan(turn / 4) * reach;
                H.loom_path_begin();
                c.move(x, y);
                c.line(x + Math.cos(slice.startAngle) * reach, y + Math.sin(slice.startAngle) * reach);
                for (let part = 0; part < count; part++) {
                    const a = slice.startAngle + part * turn, b = a + turn;
                    c.cubic(x + Math.cos(a) * reach - Math.sin(a) * k, y + Math.sin(a) * reach + Math.cos(a) * k,
                        x + Math.cos(b) * reach + Math.sin(b) * k, y + Math.sin(b) * reach - Math.cos(b) * k, x + Math.cos(b) * reach, y + Math.sin(b) * reach);
                }
                H.loom_path_close();
                H.loom_path_fill(u32(this.ink$_$_(state.data.series[slice.seriesIndex], slice.seriesIndex).faded(c.alpha).packed), bool(false));
                const place = slice.label;
                if (place == null) continue;
                const text = this.label(place.text, place.fontSize, 'bold', new Ink(1, 1, 1)), origin = place.origin(text.size);
                this.put$_$_$x$y(text, c, origin.x, origin.y);
            }
        },

        axes(plot, state, c) {
            const area = plot.area, plane = plot.plane, options = state.options, series = state.data.series, colors = new ChartColors(this.palette.isDark);
            const axes = new ChartValueAxes(plane.type, options.dualAxis, series.length, state.mask.length > 0 ? state.mask[0] : true,
                plane.left, plane.right, plot.leftTicks, plot.rightTicks, options.currency, area, Math.max(1, this.scale));
            for (const line of axes.lines) c.fill$_$_(line, tinted(colors.subscript$line(axes.line)));
            c.fill$_$_(axes.baseline, tinted(colors.subscript$line(axes.baselineLine)));
            const gray = this.palette.ink$_$_(null, 'secondary');
            for (const column of [axes.left, axes.right]) {
                const ink = column.seriesIndex != null ? this.ink$_$_(series[column.seriesIndex], column.seriesIndex) : gray;
                for (const tick of column.ticks) {
                    const text = this.label(tick.label, 11, 'regular', ink), layout = new ChartAxisLabelLayout(text.size, column.currency.length !== 0);
                    const frame = column.labelFrame(tick, layout.size);
                    if (frame == null) continue;
                    if (column.currency.length !== 0) this.coin(column.currency, c, frame.minX + layout.iconOrigin.x, frame.minY + layout.iconOrigin.y, ink);
                    this.put$_$_$x$y(text, c, frame.minX + layout.textX, frame.minY + 0.5);
                }
            }
            for (const tick of plot.xTicks) {
                const text = this.label(tick.label, 11, 'regular', gray), layout = new ChartAxisLabelLayout(text.size, false);
                const frame = ChartAxisLayout.xTickLabelFrame(tick.x, plane.data.xMin - ChartPlane.leading(plane.data, plane.type), plane.data.xMax, plane.range, area, layout.size);
                this.put$_$_$x$y(text, c, frame.minX + layout.textX, frame.minY + 0.5);
            }
        },

        header(plot, state, c, bounds) {
            if (plot.title.length !== 0) this.put$_$_$centered(this.label(plot.title, 14, 'bold', this.palette.ink$_$_(null, 'text')), c, new CGRect(0, -1, bounds.width, ChartHeaderLayout.height));
            if (!state.isZoomed) return;
            const layout = new ChartHeaderLayout(state.options), text = this.label(layout.zoomLabel, 12, 'semibold', this.palette.ink$_$_(null, layout.glass ? 'text' : 'accent'));
            const button = ChartHeaderLayout.zoomFrames(text.size).button;
            if (layout.glass) {
                c.fill$_$_$_$gradient$border$borderInk$dash(button, Radii.init$_(button.height / 2), this.tint('zoomOutBackground'), null, layout.borderWidth, this.tint('zoomOutBorder'));
            }
            this.put$_$_$centered(text, c, button);
            state.zoomOut = button;
        },

        marks(overlay, state, area, c) {
            const line = overlay.crosshairFrame;
            if (line != null) c.fill$_$_(line.offsetBy(area.minX, area.minY), this.tint('baseLine'));
            const stroke = ChartPlotOverlay.bulletLineWidth;
            for (const bullet of overlay.bullets) {
                const frame = bullet.frame.offsetBy(area.minX, area.minY).insetBy(-stroke / 2, -stroke / 2);
                c.fill$_$_$_$gradient$border$borderInk$dash(frame, Radii.init$_(frame.width / 2), this.palette.ink$_$_(null, 'card'), null, stroke,
                    this.ink$_$_(state.data.series[bullet.seriesIndex], bullet.seriesIndex));
            }
        },

        tooltip(plot, state, index, anchor, c, bounds) {
            const options = state.options, glass = options.style.isGlass, kind = plot.plane.type, series = state.data.series;
            const content = kind === ChartType.pie
                ? ChartTooltip.init$data$options$zoomed$pieSeries$sum(state.data, options, state.isZoomed, plot.slices[index].seriesIndex, plot.slices[index].sum)
                : ChartTooltip.init$data$type$options$visible$zoomed$index(state.data, kind, options, state.mask, state.isZoomed, index);
            if (content == null) return;
            const write = (text, bold, ink) => this.label(text, 12, bold ? 'bold' : 'regular', ink, bold && glass);
            const ink = role => {
                switch (role.$) {
                    case 'text': return this.palette.ink$_$_(null, 'text');
                    case 'softText': return this.palette.ink$_$_(null, 'text').faded(0.75);
                    case 'secondary': return this.palette.ink$_$_(null, 'secondary');
                    case 'series': return this.ink$_$_(series[role._0], role._0);
                }
                return null;
            };
            const drawing = new ChartTooltipDrawing(content, glass, (text, bold) => (text.length === 0 ? 0 : write(text, bold, ink(ChartTooltipDrawing.Ink.text)).size.width));
            const layout = drawing.layout;
            const x = ChartTooltipLayout.originX(anchor, layout.size.width, bounds.width);
            const box = new CGRect(Math.floor(x), plot.area.minY + 5, layout.size.width, layout.size.height);
            state.tooltip = box;
            const radius = layout.cornerRadius;
            c.shadow$_$radius$dx$dy$blur$_(box, radius, 0, 2, 8, this.tint('tooltipShadow'));
            c.fill$_$_$_$gradient$border$borderInk$dash(box, Radii.init$_(radius), this.palette.ink$_$_(null, 'card').faded(new ChartColors(this.palette.isDark).tooltipOpacity), null, 1, this.tint('tooltipBorder'));
            for (const mark of drawing.marks) {
                switch (mark.$) {
                    case 'text': {
                        const block = write(mark._0, mark.bold, ink(mark.ink));
                        this.put$_$_$x$y(block, c, box.minX + mark.baseline.x, box.minY + mark.baseline.y - (block.baselines.length > 0 ? block.baselines[0] : 0));
                        break;
                    }
                    case 'currency':
                        this.coin(mark._0, c, box.minX + mark.origin.x, box.minY + mark.origin.y, ink(mark.ink));
                        break;
                }
            }
        },

        coin(currency, c, x, y, ink) {
            const icon = ChartCurrencyIcon.init$currency(currency);
            if (icon == null) return;
            c = c.clone();
            c.t = Affine.translation(x, y).then(c.t);
            H.loom_path_begin();
            let last = CGPoint.zero;
            for (const outline of icon.outlines) {
                for (const step of outline) {
                    switch (step.$) {
                        case 'move':
                            c.move(step._0.x, step._0.y);
                            last = step._0;
                            break;
                        case 'line':
                            c.line(step._0.x, step._0.y);
                            last = step._0;
                            break;
                        case 'curve': {
                            const point = step._0, control = step.control;
                            c.cubic(last.x + (control.x - last.x) * 2 / 3, last.y + (control.y - last.y) * 2 / 3,
                                point.x + (control.x - point.x) * 2 / 3, point.y + (control.y - point.y) * 2 / 3, point.x, point.y);
                            last = point;
                            break;
                        }
                        case 'close': H.loom_path_close(); break;
                    }
                }
            }
            switch (icon.paint.$) {
                case 'stroke': H.loom_path_stroke(u32(ink.faded(c.alpha).packed), f32(icon.paint.width * c.t.magnitude), u32(0), u32(1)); break;
                case 'fill': H.loom_path_fill(u32(tinted(icon.paint._0).faded(c.alpha).packed), bool(false)); break;
            }
        },

        skeleton(options, c, bounds) {
            const base = this.tint('skeletonBase'), shine = this.tint('skeletonShine'), animated = options.animated && !this.reducesMotion;
            const phase = animated ? (this.time % 1.35) / 1.35 * 2 - 0.5 : 0.5;
            const bone = (rect, radius) => {
                const stops = new ChartSkeletonGradient(phase).stops(rect, bounds.width).map(s => ({ at: s.position, ink: base.mixed(shine, s.intensity) }));
                c.fill$_$_$_$gradient$border$borderInk$dash(rect, Radii.init$_(radius).clamped(rect.size), null, new Gradient(stops, 90));
            };
            const layout = new ChartSkeletonLayout(bounds.size, options.skeletonSeries, this.palette.isDark, animated);
            layout.roundedRects(bounds.width, text => this.type.line(text, Typesetter.chip, new Ink(0, 0, 0)).size.width, (rect, radius) => bone(rect, radius));
            if (animated) this.again(1.0 / 60);
        },

        chartPreview(e, c, bounds) {
            const state = ChartState.of(e), glass = state.options.style.isGlass;
            const area = ChartState.preview(bounds.size), radii = Radii.init$_(ChartPreviewLayout.cornerRadius(state.options.style));
            if (!(bounds.width > 1 && bounds.height > 1)) return;
            state.scale = Math.max(1, this.scale);
            const chrome = ChartPreviewLayout.selectionChrome(area, state.range, state.options.style);
            c.clipping(area, radii, clipped => {
                const miniature = state.miniature(area.size);
                if (miniature !== null) {
                    const inner = clipped.clone();
                    inner.t = Affine.translation(area.minX, area.minY).then(clipped.t);
                    for (const shape of miniature.shapes) this.paint$_$_$_$highlighting(shape, miniature.plane, inner);
                }
                const shade = this.palette.ink$_$_(null, 'track').opaque(glass ? ChartPreviewChrome.glassTintAlpha : 0.4);
                for (const frame of [chrome.leftTintFrame, chrome.rightTintFrame]) {
                    clipped.fill$_$_$_$gradient$border$borderInk$dash(frame.offsetBy(area.minX, area.minY), radii, shade);
                }
            });
            c.fill$_$_$_$gradient$border$borderInk$dash(chrome.frameRect, radii, null, null, 1.5, this.tint('previewFrame'));
            const handles = ChartPreviewChrome.handleAppearance(glass, this.palette.isDark), round = handles.cornerRadius, rim = handles.usesLightBorder ? 1.0 : 0;
            for (const handle of [chrome.leftHandleFrame, chrome.rightHandleFrame]) {
                const rect = handle.insetBy(ChartPreviewLayout.handlePadding, ChartPreviewLayout.handlePadding).offsetBy(chrome.frameRect.minX, chrome.frameRect.minY);
                c.shadow$_$radius$dx$dy$blur$_(rect, round, 0, -ChartPreviewChrome.shadowOffsetY, ChartPreviewChrome.shadowRadius, new Ink(0, 0, 0, handles.shadowOpacity));
                c.fill$_$_$_$gradient$border$borderInk$dash(rect, Radii.init$_(round), glass ? this.tint('previewHandle') : new Ink(1, 1, 1), null,
                    handles.borderWidth, new Ink(rim, rim, rim, handles.borderAlpha));
            }
        },

        chartLegend(e, c, bounds) {
            const legend = ChartLegend.of(e), state = legend.state;
            const chips = ChartLegendChip.all(state.series, state.visibleMask, bounds.width, state.options.style.isGlass, this.palette.isDark,
                text => this.type.line(text, Typesetter.chip, new Ink(0, 0, 0)).size.width);
            chips.forEach((chip, i) => {
                const ink = this.ink$_$_(state.series[i], i), frame = chip.frame.offsetBy(legend.shift(i, this.time), 0);
                const shade = role => {
                    switch (role.$) {
                        case 'white': return new Ink(1, 1, 1, role._0);
                        case 'series': return ink.faded(role._0);
                    }
                    return null;
                };
                c.fill$_$_$_$gradient$border$borderInk$dash(frame, Radii.init$_(chip.cornerRadius), chip.isFilled ? ink : null, null, chip.borderWidth, shade(chip.border));
                const sheen = chip.sheen;
                if (sheen != null) {
                    const gradient = new Gradient(ChartLegendChip.Sheen.stops.map(s => ({ at: s.at, ink: new Ink(1, 1, 1, s.alpha) })), 180);
                    c.fill$_$_$_$gradient$border$borderInk$dash(sheen.frame.offsetBy(frame.minX, frame.minY), Radii.init$_(sheen.cornerRadius), null, gradient);
                }
                this.put$_$_$centered(this.type.line(chip.title, Typesetter.chip, shade(chip.text)), c, frame);
            });
            if (legend.isShaking) this.again(1.0 / 60);
        },
    });
}
