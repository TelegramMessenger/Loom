export const LoomFocusTarget = Object.freeze({ protocol: 'LoomFocusTarget', requirements: Object.freeze([]) });
export const LoomHost = Object.freeze({ protocol: 'LoomHost', requirements: Object.freeze(['frame', 'bounds', 'isHidden', 'childHosts', 'removeFromSuperview']) });
export const LoomHostWindow = Object.freeze({ protocol: 'LoomHostWindow', requirements: Object.freeze(['frame', 'windowNumber', 'backingScaleFactor', 'isKeyWindow', 'focusTarget', 'convertPoint$toScreen', 'convertPoint$fromScreen', 'makeKeyAndOrderFront']) });
export const LoomHostLayer = Object.freeze({ protocol: 'LoomHostLayer', requirements: Object.freeze(['frame', 'bounds', 'isHidden', 'removeFromSuperlayer']) });
export const LoomFocusHost = Object.freeze({ protocol: 'LoomFocusHost', requirements: Object.freeze([...LoomHost.requirements, 'frameWindow', 'isHiddenOrHasHiddenAncestor', 'isInside']) });
export const LoomSecretTextHost = Object.freeze({ protocol: 'LoomSecretTextHost', requirements: Object.freeze([...LoomHost.requirements, 'stringValue']) });
