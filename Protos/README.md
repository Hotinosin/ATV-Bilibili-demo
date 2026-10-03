# Danmaku protocol subset

These proto3 files restore the messages already implemented by the project's
Swift codecs. They are not a full upstream Bilibili schema or a gRPC service.
Wire field numbers, scalar types, message presence, nesting and existing JSON
names are preserved. In particular, animation is field 22 and colorful is 24;
the Android files in commit 265f721 use incompatible 14/15 and were not imported.

Community cross-reference (retrieved 2026-10-04):
https://github.com/Janson20/bilibili-api-collect-mirror/blob/master/grpc_api/bilibili/community/service/dm/v1/dm.proto
DanmakuElem and DmSegMobileReply common wire fields match. The community file
contains additional messages/fields and different package/nesting/spelling;
those are not silently added to this restored application subset. Unknown fields
remain handled by SwiftProtobuf. No community comments or full service were copied.

Generation uses libprotoc 36.2 and protoc-gen-swift 1.35.1, matching the main
project's SwiftProtobuf runtime. Build the plugin from that locked checkout:

```sh
swift build --package-path /path/to/swift-protobuf --scratch-path /tmp/atv-protobuf-generator -c release --product protoc-gen-swift
PROTOC_GEN_SWIFT=/tmp/atv-protobuf-generator/release/protoc-gen-swift ruby scripts/generate-protobuf.rb
PROTOC_GEN_SWIFT=/tmp/atv-protobuf-generator/release/protoc-gen-swift ruby scripts/generate-protobuf.rb --check
ruby scripts/check-swift6-protobuf.rb --simulator
```

Do not hand-edit generated Swift files or add concurrency exemptions to them.
The generated config's unchecked conformance is generator-owned copy-on-write
storage; the existing check verifies all 23 setters use unique storage and copies
remain isolated. Generation is independent of the live WebSocket/JSON protocol.

## Validation status (2026-10-04)

Deterministic regeneration check passes. Both the saved pre-regeneration codecs
and regenerated codecs pass the same binary/JSON/text checks on tvOS Simulator,
including an independently encoded field-22/24 fixture and unknown-field retention.
The test supports ATV_DM_SOURCE and ATV_DM_VIEW_SOURCE for baseline source inputs.
Debug simulator build passes in `/tmp/atv-protobuf-regenerated-build.log`.
These checks are not exhaustive equality for every message/field or live payloads.
Real API response comparison, broader danmaku integration checks and unsigned IPA
build/verification remain pending. No playback was started for this validation.
