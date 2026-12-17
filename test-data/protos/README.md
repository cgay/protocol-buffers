This directory contains copies of `.proto` files from [Google's protobuf
implementation](https://github.com/protocolbuffers/protobuf/tree/main/src/google/protobuf)
that we use for testing. See LICENSE for their license.

`test-data/golden` has the descriptor sets protoc writes for each of them
(made with `tools/make-golden-descriptors.sh`). The golden test checks that
our descriptor pool produces exactly the same bytes.

Local changes are marked with "Dylan:" comments.
