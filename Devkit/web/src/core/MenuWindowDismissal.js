class Candidate {
    constructor(isSelf, isVisible, canBecomeMain) {
        this.isSelf = isSelf;
        this.isVisible = isVisible;
        this.canBecomeMain = canBecomeMain;
    }
    clone() { return new Candidate(this.isSelf, this.isVisible, this.canBecomeMain); }
    equals(o) { return o instanceof Candidate && this.isSelf === o.isSelf && this.isVisible === o.isVisible && this.canBecomeMain === o.canBecomeMain; }

    get isEligible() { return !this.isSelf && this.isVisible && this.canBecomeMain; }
}

class MainRestoration {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }
    static previousMain = new MainRestoration('previousMain');
    static keyWindow = new MainRestoration('keyWindow');
    static none = new MainRestoration('none');
}

export class LoomMenuWindowDismissalPolicy {
    static Candidate = Candidate;
    static MainRestoration = MainRestoration;

    static restoration(tookMain, appActive, currentMainIsSelf, currentMainVisible, previousMain, keyWindow) {
        if (!(tookMain && appActive && (currentMainIsSelf || !currentMainVisible))) return MainRestoration.none;
        if (previousMain != null && previousMain.isEligible === true) return MainRestoration.previousMain;
        if (keyWindow != null && keyWindow.isEligible === true) return MainRestoration.keyWindow;
        return MainRestoration.none;
    }
}
