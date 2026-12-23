const LOOM_CURSOR_ARROW = 0, LOOM_CURSOR_POINTING_HAND = 1, LOOM_CURSOR_I_BEAM = 2, LOOM_CURSOR_RESIZE_LEFT_RIGHT = 3,
    LOOM_CURSOR_RESIZE_UP_DOWN = 4, LOOM_CURSOR_OPEN_HAND = 5, LOOM_CURSOR_CLOSED_HAND = 6, LOOM_CURSOR_CROSSHAIR = 7,
    LOOM_CURSOR_NOT_ALLOWED = 8, LOOM_CURSOR_DRAG_COPY = 9, LOOM_CURSOR_CONTEXTUAL_MENU = 10, LOOM_CURSOR_RESIZE_NWSE = 11,
    LOOM_CURSOR_RESIZE_NESW = 12, LOOM_CURSOR_RESIZE_LEFT = 13, LOOM_CURSOR_RESIZE_RIGHT = 14, LOOM_CURSOR_RESIZE_UP = 15,
    LOOM_CURSOR_RESIZE_DOWN = 16, LOOM_CURSOR_I_BEAM_VERTICAL = 17, LOOM_CURSOR_DRAG_LINK = 18;

export class CursorName {
    static kind(name) {
        switch (name) {
            case 'pointer': case 'hand': case 'pointingHand': return LOOM_CURSOR_POINTING_HAND;
            case 'text': case 'ibeam': case 'iBeam': return LOOM_CURSOR_I_BEAM;
            case 'iBeamVertical': return LOOM_CURSOR_I_BEAM_VERTICAL;
            case 'openHand': return LOOM_CURSOR_OPEN_HAND;
            case 'closedHand': return LOOM_CURSOR_CLOSED_HAND;
            case 'crosshair': return LOOM_CURSOR_CROSSHAIR;
            case 'ew': case 'resizeLeftRight': case 'resizeHorizontal': return LOOM_CURSOR_RESIZE_LEFT_RIGHT;
            case 'resizeUpDown': case 'resizeVertical': return LOOM_CURSOR_RESIZE_UP_DOWN;
            case 'resizeLeft': return LOOM_CURSOR_RESIZE_LEFT;
            case 'resizeRight': return LOOM_CURSOR_RESIZE_RIGHT;
            case 'resizeUp': return LOOM_CURSOR_RESIZE_UP;
            case 'resizeDown': return LOOM_CURSOR_RESIZE_DOWN;
            case 'resizeNorthWestSouthEast': return LOOM_CURSOR_RESIZE_NWSE;
            case 'resizeNorthEastSouthWest': return LOOM_CURSOR_RESIZE_NESW;
            case 'operationNotAllowed': return LOOM_CURSOR_NOT_ALLOWED;
            case 'dragCopy': return LOOM_CURSOR_DRAG_COPY;
            case 'dragLink': return LOOM_CURSOR_DRAG_LINK;
            case 'contextualMenu': return LOOM_CURSOR_CONTEXTUAL_MENU;
            default: return LOOM_CURSOR_ARROW;
        }
    }
}
