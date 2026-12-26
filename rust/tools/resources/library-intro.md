# Loom libraries (generated from the host's libraries)

Use a library with `import <name>` at the top of the file, then call `name.function(…)`: pure functions in expressions, actions in action blocks.

Access: `public` works in every document, including untrusted ones such as third-party widgets; `user` needs a user or app document; `app` only screens the host ships at app trust. A document whose trust is lower than a function's access does not compile, does not load, and the call does nothing at run time. `sensitive` after the access marks a function that signs in or out, changes sign-in protection, ends sessions, deletes the account, reveals secrets or moves money: a user's change to a screen can't call it, even when the screen runs at app trust.

