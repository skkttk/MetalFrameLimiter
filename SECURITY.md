# Security and safety

Metal Frame Limiter injects code into an application process and changes graphics presentation timing, which has security and account-risk implications.

- Test against a disposable game account or offline environment first.
- Keep recoverable copies of any modified application bundles.
- Do not use the project to bypass anti-cheat, integrity checks or access controls.
- Do not attach proprietary game binaries to vulnerability reports.
- Include macOS, PlayCover and game versions in reports.

The plugin reads controller state, installs a keyboard event tap, and hooks `CAMetalLayer.nextDrawable`. It does not read account credentials or modify network traffic.
