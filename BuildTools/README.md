# BuildTools

The placeholder BuildTools target uses Swift 6 and requires macOS 13 or later.
This package hosts developer tooling; it is not linked into the tvOS application.
No current project build phase or workflow invokes it automatically.

SwiftFormat stays pinned to 0.55.5 to preserve existing formatting rules. Its
[official package manifest](https://github.com/nicklockwood/SwiftFormat/blob/0.55.5/Package.swift)
has its own older tools/language settings; the root target's Swift 6 mode does not
force dependencies to use Swift 6. Do not patch the downloaded dependency.

```sh
swift build --package-path BuildTools
swift run --package-path BuildTools swiftformat --version
ruby scripts/check-buildtools.rb
```

The regression runs SwiftFormat against a temporary stdin sample with
`--swiftversion 6` and checks idempotence. It does not format repository files.
There was no existing repository-wide SwiftFormat config or automated call path
to replace; this upgrade does not introduce an automatic formatting build step.
