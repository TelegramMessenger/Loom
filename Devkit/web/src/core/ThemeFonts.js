const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

let styles;

export class LoomThemeFonts {
    static get styles() {
        return styles ??= new Map([
            ['largeTitle', [26, 'bold']], ['title', [20, 'semibold']], ['title2', [17, 'semibold']], ['headline', [15, 'semibold']],
            ['body', [13, 'regular']], ['callout', [12, 'regular']], ['subheadline', [12, 'regular']], ['caption', [11, 'regular']], ['footnote', [10, 'regular']],
        ]);
    }

    static style(spec, styles) {
        const base = styles.get(spec.style ?? 'body') ?? styles.get('body') ?? [13, 'regular'];
        return { size: smax(1, smin(200, spec.size ?? base[0])), weight: spec.weight ?? base[1] };
    }
}
