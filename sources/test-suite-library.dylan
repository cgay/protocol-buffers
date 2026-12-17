Module: dylan-user

define library protocol-buffers-test-suite
  // Libraries from Open Dylan
  use big-integers;
  use common-dylan, import: { byte-vector, threads };
  use generic-arithmetic;
  use io;
  use system;

  // Libraries from package dependencies
  use pb-test-protos;            // generated from test-data/test-protos
  use protocol-buffers;
  use strings;
  use testworks;
  use uncommon-dylan;
end library;

define module protocol-buffers-test-suite
  // Our own modules.
  use google-protobuf;          // generated from descriptor.proto
  use pbtest2;                  // generated from test-protos/defaults2.proto
  use pbtest3;                  // generated from test-protos/scalars3.proto
  use protocol-buffers;
  use protocol-buffers-impl;
  use protocol-buffers-codegen-support;

  // Modules from Open Dylan
  use file-system;
  use format,
    rename: { format-to-string => sformat }; // for brevity
  use format-out;
  use generic-arithmetic,
    prefix: "big-",
    rename: { $maximum-integer => $maximum-big-int,
              $minimum-integer => $minimum-big-int,
              <integer> => <big-int> };
  use locators;
  use operating-system,
    import: { environment-variable, run-application };
  use print;
  use standard-io;
  use streams;
  use threads;
  use byte-vector, import: { <byte-vector> };

  // Modules from package dependencies
  use strings;
  use testworks;
  use uncommon-dylan;
end module;
