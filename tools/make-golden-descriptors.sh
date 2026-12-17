#!/bin/sh
# Regenerate test-data/golden/*.binpb, the descriptor sets protoc produces
# for the test protos in test-data/protos. The golden test compares the
# descriptor pool's output with these. Requires protoc (set PROTOC to use a
# specific one); its bundled include directory supplies the well-known types.

cd "$(dirname "$0")/../test-data"
PROTOC=${PROTOC:-protoc}
mkdir -p golden
for path in protos/google/protobuf/*.proto; do
  name=${path#protos/}
  out=golden/$(basename "$name" .proto).binpb
  "$PROTOC" -Iprotos --include_imports --descriptor_set_out="$out" "$name"
  echo "wrote $out"
done
"$PROTOC" --version > golden/PROTOC_VERSION
