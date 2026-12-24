class Press {
    constructor(name) { this.name = name; Object.freeze(this); }
    static passes = new Press('passes');
    static overScroll = new Press('overScroll');
    static hostedFirst = new Press('hostedFirst');
    toString() { return `.${this.name}`; }
}

export class LoomRaisedPlane {
    constructor(name) { this.name = name; Object.freeze(this); }
    static below = new LoomRaisedPlane('below');
    static overMedia = new LoomRaisedPlane('overMedia');
    static above = new LoomRaisedPlane('above');
    static allCases = Object.freeze([LoomRaisedPlane.below, LoomRaisedPlane.overMedia, LoomRaisedPlane.above]);
    static Press = Press;

    static belowZ = -1000;

    get clips() { return this !== LoomRaisedPlane.overMedia; }
    get fillsHost() { return this === LoomRaisedPlane.below; }
    get answers() { return this !== LoomRaisedPlane.below; }

    press(isHidden, isOwned, hasScroll) {
        if (!(this.answers && isOwned && !isHidden)) return Press.passes;
        if (this !== LoomRaisedPlane.overMedia) return Press.hostedFirst;
        return hasScroll ? Press.overScroll : Press.passes;
    }

    toString() { return `.${this.name}`; }
}
