import { LoomSymbolStyle } from '../core/SymbolStyle.js';
import { Affine } from './Affine.js';
import { Images } from './Images.js';
import { Painter } from './Painter.js';
import { GlassHost } from './Glass.js';

export function install() {
    Object.assign(Images.prototype, {
        drawsSymbol(name) { return Images.isSymbol(name) && this.holds(name); },

        symbolSize(name, symbol) {
            const style = LoomSymbolStyle.style(symbol, Images.isSymbol(name));
            if (style === null || !(style.size > 0)) return null;
            const art = this.size(name);
            if (art === null) return null;
            return style.natural(art);
        },
    });

    Object.assign(Painter.prototype, {
        symbolPlace(e, name, c, rect, radii) {
            const natural = this.images.symbolSize(name, e.style.symbol);
            if (natural === null || !(rect.width > 0) || !(rect.height > 0)) return [c, rect, radii];
            switch (e.style.contentMode) {
                case '':
                    return [c, LoomSymbolStyle.drawRect(natural, rect.size, true).offsetBy(rect.minX, rect.minY), radii];
                case 'center': {
                    const art = this.images.size(name);
                    const raster = art === null ? null : LoomSymbolStyle.rasterSize(natural, e.style.contentMode, false, GlassHost.scale);
                    if (art === null || raster === null) return [c, rect, radii];
                    const k = raster.width / art.width, x = rect.midX, y = rect.midY;
                    const scaled = c.clone();
                    scaled.t = Affine.translation(-x, -y).then(Affine.scale(k, k)).then(Affine.translation(x, y)).then(c.t);
                    return [scaled, rect.insetBy((rect.width - rect.width / k) / 2, (rect.height - rect.height / k) / 2), radii.map(r => r / k)];
                }
                default:
                    return [c, rect, radii];
            }
        },
    });
}
