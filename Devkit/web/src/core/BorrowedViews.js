export class BorrowedViewsPlace {
    static content(of) { return { $: 'content', of }; }
    static above(view, inView) { return { $: 'above', _0: view, in: inView }; }
    static bottom(of) { return { $: 'bottom', of }; }
    static nowhere = Object.freeze({ $: 'nowhere' });
}

class Loan {
    constructor(view, home, window, frame, below) {
        this.view = view;
        this.home = home;
        this.window = window;
        this.frame = frame;
        this.below = below;
    }

    nearest(views) {
        for (const s of this.below) {
            const sibling = s.view;
            if (sibling == null) continue;
            if (views.some(v => v === sibling)) return sibling;
        }
        return null;
    }
}

export class BorrowedViews {
    static Place = BorrowedViewsPlace;

    constructor() {
        this.loans = [];
    }

    clone() {
        const c = new BorrowedViews();
        c.loans = this.loans.slice();
        return c;
    }

    get lastFirst() { return this.loans.slice().reverse().map(l => l.view); }

    contains(view) { return this.loans.some(l => l.view === view); }

    borrow(view, frame, home, siblings, window) {
        if (this.contains(view)) return;
        home = home ?? null;
        window = window ?? null;
        const end = siblings.findIndex(s => s === view);
        const below = (end < 0 ? siblings.slice() : siblings.slice(0, end)).reverse();
        for (const loan of this.loans) {
            if (!(loan.home === home && !loan.below.some(s => s.view === view))) continue;
            const nearest = loan.nearest(siblings.concat(below));
            if (nearest === null) {
                below.push(loan.view);
                continue;
            }
            const index = below.findIndex(v => v === nearest);
            if (index >= 0) below.splice(index, 0, loan.view);
        }
        this.loans.push(new Loan(view, home, window, frame, below.map(v => ({ view: v }))));
    }

    release(view) { return this.take(view) !== null; }

    giveBack(view, siblings) {
        const loan = this.take(view);
        if (loan === null) return null;
        if (loan.window != null) return { place: BorrowedViewsPlace.content(loan.window), frame: loan.frame };
        const home = loan.home;
        if (home == null) return { place: BorrowedViewsPlace.nowhere, frame: loan.frame };
        const nearest = loan.nearest(siblings(home));
        return { place: nearest !== null ? BorrowedViewsPlace.above(nearest, home) : BorrowedViewsPlace.bottom(home), frame: loan.frame };
    }

    take(view) {
        const index = this.loans.findIndex(l => l.view === view);
        if (index < 0) return null;
        return this.loans.splice(index, 1)[0];
    }
}
