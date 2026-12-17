Module: protocol-buffers-test-suite
Synopsis: Check our binary encoding against Google's protoc.

// These tests use protoc's --encode and --decode options, which convert
// between text format and binary format, to check that protoc can read the
// bytes we write and that we write the same bytes protoc does. They are
// skipped if protoc isn't available. Set the PROTOC environment variable to
// use a specific protoc; otherwise "protoc" on PATH or /opt/bin/protoc is used.

define function find-protoc () => (protoc :: false-or(<string>))
  let env = environment-variable("PROTOC");
  if (env & ~empty?(env))
    env
  else
    let path = environment-variable("PATH") | "";
    let dirs = concat(split(path, ':'), #["/opt/bin"]);
    block (return)
      for (dir in dirs)
        if (~empty?(dir))
          let candidate = concat(dir, "/protoc");
          if (file-exists?(candidate))
            return(candidate)
          end;
        end;
      end;
      #f
    end
  end
end function;

define function protoc-available? () => (run? :: <bool>, reason :: false-or(<string>))
  if (find-protoc())
    values(#t, #f)
  else
    values(#f, "protoc not found (set PROTOC or put protoc on PATH)")
  end
end function;

define function write-file-bytes
    (file :: <file-locator>, bytes :: <byte-vector>) => ()
  with-open-file (stream = file, direction: #"output", element-type: <byte>,
                  if-exists: #"replace")
    write(stream, bytes);
  end;
end function;

define function read-file-bytes (file :: <file-locator>) => (bytes :: <byte-vector>)
  with-open-file (stream = file, direction: #"input", element-type: <byte>)
    let contents = read-to-end(stream);
    let bytes = make(<byte-vector>, size: contents.size);
    for (b in contents, i from 0)
      bytes[i] := b;
    end;
    bytes
  end
end function;

// Run protoc on `proto-file` (by default test-data/descriptor.proto) with `mode` ("encode" or
// "decode") for message type `type`, reading `input` and writing `output`.
// Returns protoc's exit code.
define function run-protoc
    (mode :: <string>, type :: <string>,
     input :: <file-locator>, output :: <file-locator>,
     #key proto-file = "descriptor.proto",
          include-directory = test-data-directory())
 => (exit-code :: <int>)
  let command = sformat("%s -I%s --%s=%s %s < %s > %s",
                        find-protoc(), include-directory, mode, type,
                        proto-file, input, output);
  let exit-code = run-application(command, under-shell?: #t);
  exit-code
end function;

// Serialize the FileDescriptorProto for descriptor.proto, have protoc decode
// it to text format and re-encode it, and check that protoc's bytes match
// ours.
define test test-protoc-reads-our-bytes (when: protoc-available?)
  remove-all-keys!($descriptors); // other tests parse descriptor.proto too.
  let dir = test-temp-directory();
  let ours = file-locator(dir, "ours.binpb");
  let text = file-locator(dir, "ours.txtpb");
  let theirs = file-locator(dir, "theirs.binpb");
  let type = "google.protobuf.FileDescriptorProto";
  let file = parse-file(test-data-file("descriptor.proto"));
  let our-bytes = serialize-message(file);
  write-file-bytes(ours, our-bytes);
  assert-equal(0, run-protoc("decode", type, ours, text), "protoc decodes our bytes");
  assert-equal(0, run-protoc("encode", type, text, theirs), "protoc re-encodes them");
  assert-equal(our-bytes, read-file-bytes(theirs), "protoc's bytes match ours");
end test;

// Have protoc encode a message with 64-bit, double, bytes and nested values
// from text format, then check that we parse the values correctly and that
// re-serializing gives protoc's bytes.
define test test-we-read-protoc-bytes (when: protoc-available?)
  let dir = test-temp-directory();
  let text = file-locator(dir, "option.txtpb");
  let theirs = file-locator(dir, "option.binpb");
  with-open-file (stream = text, direction: #"output", if-exists: #"replace")
    write(stream, """
                  name { name_part: "foo" is_extension: false }
                  name { name_part: "bar.baz" is_extension: true }
                  identifier_value: "ident"
                  positive_int_value: 18446744073709551615
                  negative_int_value: -9223372036854775808
                  double_value: -1234.5
                  string_value: "\\000\\001\\377"
                  aggregate_value: "agg"

                  """);
  end;
  assert-equal(0, run-protoc("encode", "google.protobuf.UninterpretedOption", text, theirs));
  let their-bytes = read-file-bytes(theirs);
  let option = parse-message(<uninterpreted-option>, their-bytes);
  let names = option.uninterpreted-option-name;
  assert-equal(2, names.size);
  assert-equal("foo", names[0].uninterpreted-option-name-part-name-part);
  assert-false(names[0].uninterpreted-option-name-part-is-extension);
  assert-true(has-uninterpreted-option-name-part-is-extension?(names[0]));
  assert-equal("bar.baz", names[1].uninterpreted-option-name-part-name-part);
  assert-true(names[1].uninterpreted-option-name-part-is-extension);
  assert-equal("ident", option.uninterpreted-option-identifier-value);
  assert-equal($max-uint64, option.uninterpreted-option-positive-int-value);
  assert-equal($min-int64, option.uninterpreted-option-negative-int-value);
  assert-equal(-1234.5d0, option.uninterpreted-option-double-value);
  assert-equal(bytes(0, 1, 255), option.uninterpreted-option-string-value);
  assert-equal("agg", option.uninterpreted-option-aggregate-value);
  assert-equal(their-bytes, serialize-message(option));
end test;

// Have protoc encode proto3 and proto2 messages from the generated test
// library and check that we read the same values and re-serialize to
// protoc's bytes.
define test test-protoc-generated-messages (when: protoc-available?)
  let dir = test-temp-directory();
  let include = subdirectory-locator(test-data-directory(), "test-protos");
  local method encode (type, proto-file, text-content) => (bytes)
          let text = file-locator(dir, "in.txtpb");
          let binary = file-locator(dir, "out.binpb");
          with-open-file (stream = text, direction: #"output", if-exists: #"replace")
            write(stream, text-content);
          end;
          assert-equal(0, run-protoc("encode", type, text, binary,
                                     proto-file: proto-file,
                                     include-directory: include));
          read-file-bytes(binary)
        end;
  let their-bytes
    = encode("pbtest3.Scalars", "scalars3.proto", """
             i32: -7 i64: -9223372036854775808 u64: 18446744073709551615
             s64: -3 d: 2.5 f: -0.5 b: true s: "str" by: "\\001\\002"
             kind: KIND_A packed_ints: [1, 300, -1] kinds: [KIND_A, KIND_UNSPECIFIED]
             strings: "x" strings: "" opt_i32: 0 opt_b: false
             child { i32: 1 }

             """);
  let msg = parse-message(<scalars>, their-bytes);
  assert-equal(-7, msg.scalars-i32);
  assert-equal($min-int64, msg.scalars-i64);
  assert-equal($max-uint64, msg.scalars-u64);
  assert-equal(-3, msg.scalars-s64);
  assert-equal(2.5d0, msg.scalars-d);
  assert-equal(-0.5s0, msg.scalars-f);
  assert-true(msg.scalars-b);
  assert-equal("str", msg.scalars-s);
  assert-equal(bytes(1, 2), msg.scalars-by);
  assert-equal($kind-kind-a, msg.scalars-kind);
  assert-equal(#[1, 300, -1], as(<vector>, msg.scalars-packed-ints));
  assert-equal(vector($kind-kind-a, $kind-kind-unspecified),
               as(<vector>, msg.scalars-kinds));
  assert-equal(#["x", ""], as(<vector>, msg.scalars-strings));
  assert-true(has-scalars-opt-i32?(msg));
  assert-equal(0, msg.scalars-opt-i32);
  assert-true(has-scalars-opt-b?(msg));
  assert-false(msg.scalars-opt-b);
  assert-equal(1, msg.scalars-child.scalars-i32);
  assert-equal(their-bytes, serialize-message(msg));

  let their-bytes
    = encode("pbtest2.Defaults", "defaults2.proto", """
             d_int32: -45 d_uint64: 7 d_color: GREEN d_bool: false

             """);
  let msg = parse-message(<defaults>, their-bytes);
  assert-true(has-defaults-d-int32?(msg), "set to its default value");
  assert-equal(-45, msg.defaults-d-int32);
  assert-equal(7, msg.defaults-d-uint64);
  assert-true(has-defaults-d-color?(msg));
  assert-true(has-defaults-d-bool?(msg));
  assert-false(msg.defaults-d-bool);
  assert-false(has-defaults-d-string?(msg));
  assert-equal(their-bytes, serialize-message(msg));
end test;
