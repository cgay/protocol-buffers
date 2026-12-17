Module: protocol-buffers-test-suite
Synopsis: Tests for message-level APIs: presence, defaults, required fields,
          copying and equality.


define test test-default-values ()
  let options = make(<file-options>);
  // Enum field with [default = SPEED].
  assert-false(has-file-options-optimize-for?(options));
  assert-equal($file-options-optimize-mode-speed, options.file-options-optimize-for);
  // Bool field with [default = true].
  assert-false(has-file-options-cc-enable-arenas?(options));
  assert-true(options.file-options-cc-enable-arenas);
  // Unset fields with defaults aren't serialized...
  assert-equal(bytes(), serialize-message(options));
  // ...but explicitly set ones are, even when set to the default.
  options.file-options-optimize-for := $file-options-optimize-mode-speed;
  assert-true(has-file-options-optimize-for?(options));
  assert-equal(bytes(#x48, #x01), serialize-message(options));
  clear-file-options-optimize-for(options);
  assert-false(has-file-options-optimize-for?(options));
  assert-equal(bytes(), serialize-message(options));
end test;

define test test-clear-field ()
  let file = make(<file-descriptor-proto>, name: "foo.proto");
  assert-true(has-file-descriptor-proto-name?(file));
  clear-file-descriptor-proto-name(file);
  assert-false(has-file-descriptor-proto-name?(file));
  add-file-descriptor-proto-dependency(file, "bar.proto");
  clear-file-descriptor-proto-dependency(file);
  assert-false(file.file-descriptor-proto-dependency);
end test;

define test test-required-fields ()
  let part = make(<uninterpreted-option-name-part>, name-part: "x");
  let option = make(<uninterpreted-option>);
  add-uninterpreted-option-name(option, part);
  assert-false(message-initialized?(option));
  assert-equal(#["name[0].is_extension"],
               as(<vector>, missing-required-fields(option)));
  assert-signals(<missing-required-fields-error>, serialize-message(option));
  let partial-bytes = serialize-message(option, partial?: #t);
  assert-signals(<missing-required-fields-error>,
                 parse-message(<uninterpreted-option>, partial-bytes));
  assert-no-errors(parse-message(<uninterpreted-option>, partial-bytes, partial?: #t));
  part.uninterpreted-option-name-part-is-extension := #f;
  assert-true(message-initialized?(option));
  assert-no-errors(serialize-message(option));
end test;

define test test-copy-and-equality ()
  let file = load-test-file("descriptor.proto");
  let copy = copy-message(file);
  assert-false(file == copy);
  assert-true(message=(file, copy));
  assert-equal(file, copy);
  assert-false(file.file-descriptor-proto-message-type[0]
                 == copy.file-descriptor-proto-message-type[0],
               "copy is deep");
  copy.file-descriptor-proto-package := "changed";
  assert-false(message=(file, copy));
  assert-equal("google.protobuf", file.file-descriptor-proto-package);
  assert-false(message=(make(<file-options>), make(<message-options>)),
               "different classes are never equal");
end test;

// Check the Dylan expressions generated for [default = ...] values.
define test test-default-value-expressions ()
  let stream = make(<string-stream>, direction: #"input", contents: #r"""
    syntax = "proto2";
    package dflt;
    enum Color { RED = 0; GREEN = 1; }
    message M {
      optional int32 i32 = 1 [default = -45];
      optional uint32 u32 = 2 [default = 0xFFFFFFFF];
      optional uint64 u64 = 3 [default = 0xFFFFFFFFFFFFFFFF];
      optional double d = 4 [default = -inf];
      optional float f = 5 [default = 51.5];
      optional bool b = 6 [default = true];
      optional string s = 7 [default = "a\"b\n"];
      optional bytes by = 8 [default = "\0\001\xfe"];
      optional Color c = 9 [default = GREEN];
      optional int32 none = 10;
    }
    """);
  let pool = make(<descriptor-pool>);
  let file = add-file(pool, parse-file-stream(stream, "dflt.proto"));
  let message = file.file-descriptor-proto-message-type[0];
  let fields = message.descriptor-proto-field;
  local method default-of (index)
          let field = fields[index];
          values(field.field-descriptor-proto-default-value,
                 dynamic-bind (*pool* = pool)
                   default-value-expression(file, message, field)
                 end)
        end;
  let (text, expr) = default-of(0);
  assert-equal("-45", text);
  assert-equal("-45", expr);
  let (text, expr) = default-of(1);
  assert-equal("4294967295", text);
  assert-equal("4294967295", expr);
  let (text, expr) = default-of(2);
  assert-equal("18446744073709551615", text);
  assert-equal("%integer-default(\"18446744073709551615\")", expr);
  let (text, expr) = default-of(3);
  assert-equal("-inf", text);
  assert-equal("%double-default(\"-inf\")", expr);
  let (text, expr) = default-of(4);
  assert-equal("51.5", text);
  assert-equal("as(<single-float>, %double-default(\"51.5\"))", expr);
  let (text, expr) = default-of(5);
  assert-equal("true", text);
  assert-equal("#t", expr);
  let (text, expr) = default-of(6);
  assert-equal("a\"b\n", text);
  assert-equal("\"a\\\"b\\<a>\"", expr);
  let (text, expr) = default-of(7);
  assert-equal("%bytes-default(\"\\<0>\\<1>\\<fe>\")", expr);
  let (text, expr) = default-of(8);
  assert-equal("GREEN", text);
  assert-equal("$color-green", expr);
  let (text, expr) = default-of(9);
  assert-false(text);
  assert-false(expr);
  // The float default must be a valid Dylan expression of the right type;
  // its exact text depends on float printing.
  let (text, expr) = default-of(4);
  assert-true(starts-with?(expr, "as(<single-float>, "), expr);
end test;

// Defaults for every scalar type, from test-data/test-protos/defaults2.proto.
define test test-proto2-default-values ()
  let msg = make(<defaults>);
  assert-equal(-45, msg.defaults-d-int32);
  assert-equal($min-int64, msg.defaults-d-int64);
  assert-equal(#xFFFFFFFF, msg.defaults-d-uint32);
  assert-equal($max-uint64, msg.defaults-d-uint64);
  assert-equal(-46, msg.defaults-d-sint32);
  assert-equal(47, msg.defaults-d-sint64);
  assert-equal(48, msg.defaults-d-fixed32);
  assert-equal(49, msg.defaults-d-fixed64);
  assert-equal(-50, msg.defaults-d-sfixed32);
  assert-equal(-51, msg.defaults-d-sfixed64);
  assert-equal(51.5s0, msg.defaults-d-float);
  assert-equal(-1.0d0 / 0.0d0, msg.defaults-d-double);
  assert-true(msg.defaults-d-bool);
  assert-equal("hello \"world\"\n", msg.defaults-d-string);
  assert-equal(bytes(0, 1, #xfe), msg.defaults-d-bytes);
  assert-equal($color-green, msg.defaults-d-color);
  assert-false(msg.defaults-no-default);
  assert-false(has-defaults-d-int32?(msg));
  assert-false(has-defaults-d-color?(msg));
  assert-equal(bytes(), serialize-message(msg));
  msg.defaults-d-int32 := 3;
  assert-true(has-defaults-d-int32?(msg));
  assert-equal(bytes(#x08, #x03), serialize-message(msg));
  clear-defaults-d-int32(msg);
  assert-equal(-45, msg.defaults-d-int32);
  assert-equal(bytes(), serialize-message(msg));
end test;

// Proto2 enums are closed: an unknown value is kept as an unknown field.
define test test-proto2-unknown-enum-value ()
  let wire = bytes(#x80, #x01, #x09); // field 16 (d_color) = 9
  let msg = parse-message(<defaults>, wire);
  assert-false(has-defaults-d-color?(msg));
  assert-equal($color-green, msg.defaults-d-color);
  assert-equal(wire, serialize-message(msg));
end test;

define test test-required-field-paths ()
  let msg = make(<required>);
  let child = make(<required>);
  msg.required-child := child;
  add-required-children(msg, make(<required>, id: 1));
  add-required-children(msg, make(<required>));
  assert-equal(#["id", "child.id", "children[1].id"],
               as(<vector>, missing-required-fields(msg)));
  assert-signals(<missing-required-fields-error>, serialize-message(msg));
  msg.required-id := 0;
  child.required-id := 0;
  msg.required-children[1].required-id := 2;
  assert-true(message-initialized?(msg));
  let copy = parse-message(<required>, serialize-message(msg));
  assert-equal(msg, copy);
  assert-equal(2, copy.required-children[1].required-id);
end test;

// Proto3 fields without explicit presence are written only when they don't
// have the default value.
define test test-proto3-implicit-presence ()
  let msg = make(<scalars>);
  assert-equal(0, msg.scalars-i32);
  assert-equal("", msg.scalars-s);
  assert-equal($kind-kind-unspecified, msg.scalars-kind);
  assert-equal(bytes(), serialize-message(msg));
  msg.scalars-i32 := 0;
  msg.scalars-kind := $kind-kind-unspecified;
  msg.scalars-s := "";
  assert-equal(bytes(), serialize-message(msg));
  msg.scalars-i32 := 5;
  msg.scalars-kind := $kind-kind-a;
  assert-equal(bytes(#x08, #x05, #x50, #x01), serialize-message(msg));
  clear-scalars-i32(msg);
  clear-scalars-kind(msg);
  assert-equal(bytes(), serialize-message(msg));
  // Proto3 optional fields have explicit presence.
  msg.scalars-opt-i32 := 0;
  msg.scalars-opt-b := #f;
  assert-true(has-scalars-opt-i32?(msg));
  assert-true(has-scalars-opt-b?(msg));
  assert-equal(bytes(#x70, #x00, #x78, #x00), serialize-message(msg));
end test;

define test test-proto3-repeated-fields ()
  let msg = make(<scalars>);
  add-scalars-packed-ints(msg, 1);
  add-scalars-packed-ints(msg, 300);
  add-scalars-strings(msg, "a");
  add-scalars-strings(msg, "");
  assert-equal(bytes(#x5a, #x03, #x01, #xac, #x02, // packed
                     #x6a, #x01, #x61, #x6a, #x00), // not packed
               serialize-message(msg));
  // Parsers must accept packable fields in unpacked form too.
  let parsed = parse-message(<scalars>, bytes(#x58, #x01, #x58, #x02, #x60, #x01));
  assert-equal(#[1, 2], as(<vector>, parsed.scalars-packed-ints));
  assert-equal(vector($kind-kind-a), as(<vector>, parsed.scalars-kinds));
  assert-equal(bytes(#x5a, #x02, #x01, #x02, #x62, #x01, #x01),
               serialize-message(parsed));
end test;

// Proto3 enums are open: unknown values are kept in the field.
define test test-proto3-unknown-enum-value ()
  let wire = bytes(#x50, #x07);
  let msg = parse-message(<scalars>, wire);
  assert-equal(7, msg.scalars-kind.enum-value);
  assert-false(enum-value-to-enum(<kind>, 7));
  assert-equal(wire, serialize-message(msg));
end test;
