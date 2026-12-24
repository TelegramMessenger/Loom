export class LoomWheelGuard {
    static guards(top, flag) {
        let element = top;
        while (element != null) {
            if (flag(element)) return true;
            element = element.parent;
        }
        return false;
    }

    static holdsPages(top) {
        return LoomWheelGuard.guards(top, e => e.style.blocksPaging);
    }
}
