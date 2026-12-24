import { TextBlock } from './Typesetter.js';

export class ElementText {
    static widthsKept = 3;

    constructor(e, content, generation) {
        this.stamp = e.styleStamp;
        this.generation = generation;
        this.content = content;
        this.blocks = [];
        this.measured = ElementText.measured(e);
    }

    static measured(e) {
        const layout = e.textLayout;
        if (layout instanceof ElementText) return layout.measured;
        return layout instanceof TextBlock ? layout : null;
    }

    serves(e, generation) { return this.stamp === e.styleStamp && this.generation === generation; }

    block(width, make) {
        const known = this.blocks.find(b => b.width === width);
        if (known !== undefined) return known.block;
        const made = make();
        if (this.blocks.length === ElementText.widthsKept) this.blocks.shift();
        this.blocks.push({ width, block: made });
        return made;
    }
}
