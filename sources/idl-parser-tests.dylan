Module: protocol-buffers-test-suite
Synopsis: Tests for idl-parser.dylan and descriptor-pool.dylan


define function parser-for (input :: <string>) => (p :: <parser>)
  make(<parser>,
       lexer: make(<lexer>,
                   stream: make(<string-stream>,
                                contents: input)))
end function;

// Parse `text` as the file `name` (without linking it).
define function parse-string
    (text :: <string>, #key name = "test.proto") => (file :: <file-descriptor-proto>)
  parse-file-stream(make(<string-stream>, contents: text, direction: #"input"), name)
end function;

// Parse and link `text` in a new pool. Returns the file and the pool.
define function link-string
    (text :: <string>, #key name = "test.proto")
 => (file :: <file-descriptor-proto>, pool :: <descriptor-pool>)
  let pool = make(<descriptor-pool>);
  values(add-file(pool, parse-string(text, name: name)), pool)
end function;

// Load `name` from the test-data directory into a new pool.
define function load-test-file
    (name :: <string>) => (file :: <file-descriptor-proto>, pool :: <descriptor-pool>)
  let pool = make(<descriptor-pool>, import-path: list(test-data-directory()));
  values(load-file(pool, name), pool)
end function;

// Check that parsing and linking `text` signals an error whose message
// contains `want`.
define function check-error (text :: <string>, want :: <string>) => ()
  block ()
    link-string(text);
    assert-true(#f, "got no error for %=", text);
  exception (err :: <protocol-buffer-error>)
    let err-text = sformat("%s", err);
    assert-true(find-substring(err-text, want),
                "didn't find %= in error %=", want, err-text);
  end;
end function;

define test test-parse-reserved/good ()
  let file = parse-string("""
    message GoodRes {
      reserved 10, 20 to 30, 40 to max;
      reserved "foo", "bar";
    }
    enum E {
      reserved -5 to -1, 10 to max;
      reserved "X";
      A = 0;
    }
    """);
  let msg = file.file-descriptor-proto-message-type[0];
  let ranges = map(method (r)
                     list(r.descriptor-proto-reserved-range-start,
                          r.descriptor-proto-reserved-range-end)
                   end,
                   descriptor-proto-reserved-range(msg));
  assert-equal(#[#(10, 11), #(20, 31), #(40, 536_870_912)], as(<vector>, ranges));
  assert-equal(#["foo", "bar"], as(<vector>, descriptor-proto-reserved-name(msg)));
  let enum = file.file-descriptor-proto-enum-type[0];
  let ranges = map(method (r)
                     list(r.enum-descriptor-proto-enum-reserved-range-start,
                          r.enum-descriptor-proto-enum-reserved-range-end)
                   end,
                   enum.enum-descriptor-proto-reserved-range);
  // Enum reserved ranges are inclusive.
  assert-equal(#[#(-5, -1), #(10, 2147483647)], as(<vector>, ranges));
  assert-equal(#["X"], as(<vector>, enum.enum-descriptor-proto-reserved-name));
end test;

define test test-parse-reserved/bad ()
  for (item in #(#("message Bad1 { reserved 10.2; }", "expected a field number"),
                 #("message Bad2 { reserved 0; }",    "must be in the range 1-"),
                 #("message Bad3 { reserved 1-10; }", "expected"),
                 #("message Bad4 { reserved 8 9; }",  "expected"),
                 #("message Bad5 { reserved abc; }",  "expected a field number"),
                 #("message Bad6 { reserved \"9a\"; }", "not a valid identifier"),
                 #("message Bad7 { reserved 10; optional string foo = 10; }", "reserved"),
                 #("message Bad8 { reserved 10 to 20; reserved 15 to 25; }", "overlap"),
                 #("message Bad9 { reserved 10; reserved 10; }", "overlap")))
    let (text, want) = apply(values, item);
    check-error(text, want);
  end;
end test;

define test test-parse-extensions/good ()
  let file = parse-string("message GoodExt { extensions 10, 20 to 30, 40 to max; }");
  let msg = file.file-descriptor-proto-message-type[0];
  let ranges = map(method (r)
                     list(r.descriptor-proto-extension-range-start,
                          r.descriptor-proto-extension-range-end)
                   end,
                   descriptor-proto-extension-range(msg));
  assert-equal(#[#(10, 11), #(20, 31), #(40, 536_870_912)], as(<vector>, ranges));
end test;

define test test-parse-extensions/bad ()
  for (item in #(#("message ExtBad1 { extensions 10.2; }", "expected an extension number"),
                 #("message ExtBad2 { extensions 0; }",    "must be in the range 1-"),
                 #("message ExtBad3 { extensions 1-10; }", "expected"),
                 #("message ExtBad4 { extensions 8 9; }",  "expected"),
                 #("message ExtBad5 { extensions abc; }",  "expected an extension number"),
                 #("message ExtBad6 { extensions 10; optional string foo = 10; }",
                   "extension range"),
                 #("message ExtBad7 { extensions 10 to 20; extensions 15 to 25; }",
                   "overlap"),
                 #("message ExtBad8 { extensions 10; extensions 10; }", "overlap")))
    let (text, want) = apply(values, item);
    check-error(text, want);
  end;
end test;

define test test-parse-uninterpreted-option-name ()
  let parts = parse-uninterpreted-option-name(parser-for("abc ="));
  expect-equal(1, parts.size);
  assert-equal("abc", uninterpreted-option-name-part-name-part(parts[0]));
  assert-equal(#f, uninterpreted-option-name-part-is-extension(parts[0]));

  let parts = parse-uninterpreted-option-name(parser-for("foo.(.bar.baz).moo ="));
  assert-equal(3, parts.size);
  assert-equal("foo", uninterpreted-option-name-part-name-part(parts[0]));
  assert-equal(#f, uninterpreted-option-name-part-is-extension(parts[0]));
  assert-equal(".bar.baz", uninterpreted-option-name-part-name-part(parts[1]));
  assert-equal(#t, uninterpreted-option-name-part-is-extension(parts[1]));
  assert-equal("moo", uninterpreted-option-name-part-name-part(parts[2]));
  assert-equal(#f, uninterpreted-option-name-part-is-extension(parts[2]));
end test;

define test test-parse-field-options ()
  let file = parse-string("""
    message M {
      optional bool b = 1 [default = true, deprecated = true, (unknown) = -123];
      optional int32 i = 2 [json_name = "eye"];
    }
    """);
  let fields = file.file-descriptor-proto-message-type[0].descriptor-proto-field;
  let b = fields[0];
  assert-equal("true", b.field-descriptor-proto-default-value);
  // Options stay uninterpreted until the file is linked.
  let options = b.field-descriptor-proto-options.field-options-uninterpreted-option;
  assert-equal(2, options.size);
  assert-equal("deprecated", options[0].uninterpreted-option-name[0]
                               .uninterpreted-option-name-part-name-part);
  assert-equal("true", options[0].uninterpreted-option-identifier-value);
  assert-equal(-123, options[1].uninterpreted-option-negative-int-value);
  let i = fields[1];
  assert-equal("eye", i.field-descriptor-proto-json-name);
  assert-false(i.field-descriptor-proto-options);
end test;

define test test-link-interprets-options ()
  let file = link-string("""
    syntax = "proto2";
    package p;
    option java_package = "com.example";
    option optimize_for = CODE_SIZE;
    message M {
      option deprecated = true;
      repeated int32 a = 1 [deprecated = true, packed = false];
    }
    enum E { option allow_alias = true; X = 0; Y = 0 [deprecated = true]; }
    """);
  let options = file.file-descriptor-proto-options;
  assert-equal("com.example", options.file-options-java-package);
  assert-equal($file-options-optimize-mode-code-size, options.file-options-optimize-for);
  assert-false(options.file-options-uninterpreted-option);
  let message = file.file-descriptor-proto-message-type[0];
  assert-true(message.descriptor-proto-options.message-options-deprecated);
  let field-options = message.descriptor-proto-field[0].field-descriptor-proto-options;
  assert-true(field-options.field-options-deprecated);
  assert-true(has-field-options-packed?(field-options));
  assert-false(field-options.field-options-packed);
  let enum = file.file-descriptor-proto-enum-type[0];
  assert-true(enum.enum-descriptor-proto-options.enum-options-allow-alias);
  assert-true(enum.enum-descriptor-proto-value[1].enum-value-descriptor-proto-options
                .enum-value-options-deprecated);
end test;

define test test-link-resolves-types ()
  let (file, pool) = link-string("""
    syntax = "proto3";
    package a.b;
    message Outer {
      message Inner { Kind k = 1; }
      Inner inner = 1;
      .a.b.Outer.Inner absolute = 2;
      map<string, Inner> by_name = 3;
      optional int32 maybe = 4;
    }
    enum Kind { KIND_UNKNOWN = 0; }
    service S { rpc Call (Outer) returns (stream Outer.Inner); }
    """);
  let outer = file.file-descriptor-proto-message-type[0];
  let fields = outer.descriptor-proto-field;
  assert-equal(".a.b.Outer.Inner", fields[0].field-descriptor-proto-type-name);
  assert-equal($field-descriptor-proto-type-type-message, fields[0].field-descriptor-proto-type);
  assert-equal(".a.b.Outer.Inner", fields[1].field-descriptor-proto-type-name);
  assert-equal("byName", fields[2].field-descriptor-proto-json-name);
  assert-equal(".a.b.Outer.ByNameEntry", fields[2].field-descriptor-proto-type-name);
  let entry = find-descriptor(pool, "a.b.Outer.ByNameEntry");
  assert-true(entry.descriptor-proto-options.message-options-map-entry);
  // proto3 optional gets a synthetic oneof.
  assert-equal(0, fields[3].field-descriptor-proto-oneof-index);
  assert-equal("_maybe", outer.descriptor-proto-oneof-decl[0].oneof-descriptor-proto-name);
  let inner = find-descriptor(pool, ".a.b.Outer.Inner");
  let k = inner.descriptor-proto-field[0];
  assert-equal(".a.b.Kind", k.field-descriptor-proto-type-name);
  assert-equal($field-descriptor-proto-type-type-enum, k.field-descriptor-proto-type);
  let meth = file.file-descriptor-proto-service[0].service-descriptor-proto-method[0];
  assert-equal(".a.b.Outer", meth.method-descriptor-proto-input-type);
  assert-equal(".a.b.Outer.Inner", meth.method-descriptor-proto-output-type);
  assert-false(has-method-descriptor-proto-client-streaming?(meth));
  assert-true(meth.method-descriptor-proto-server-streaming);
end test;

define test test-link-errors ()
  check-error("message M { optional Missing m = 1; }", "not defined");
  check-error("message M { optional int32 a = 1; optional int32 b = 1; }",
              "already been used");
  check-error("message M { optional int32 a = 1; optional int32 a = 2; }",
              "already defined");
  check-error("enum E { A = 0; } enum F { A = 1; }", "C++ scoping");
  check-error("enum E { A = 0; B = 0; }", "allow_alias");
  check-error("syntax = \"proto3\"; enum E { A = 1; }", "must be zero");
  check-error("syntax = \"proto3\"; message M { required int32 a = 1; }", "proto3");
  check-error("message M { optional int32 a = 1 [bogus = 1]; }", "unknown");
  check-error("import \"missing.proto\";", "not found");
end test;

define test test-parse-descriptor-dot-proto ()
  assert-no-errors(load-test-file("descriptor.proto"));
end test;

// Verify that end-of-line comments attach to the appropriate descriptor.
define test test-parser-attached-eol-comments ()
  let (file, comments) = parse-file-stream(make(<string-stream>, contents: """
    message Attached {
      // before
      optional int32 foo = 3; // eol
      // don't attach this
    }
    """), "test.proto");
  let message = file.file-descriptor-proto-message-type[0];
  assert-equal(1, size(descriptor-proto-field(message)));
  let field = descriptor-proto-field(message)[0];
  assert-equal(#["// before", "// eol"], map-as(<vector>, token-text, comments[field]));
end test;

define test test-parse-oneof ()
  let (file, pool) = link-string("""
    syntax = "proto2";
    package abc;
    message M1 {
      optional int32 before = 1;
      oneof oneof_x {
        int32  iii = 2;
        string sss = 3;
        group Ggg = 4 { optional int32 x = 5; }
      }
      optional int32 after = 6;
    }
    """);
  let m1 = find-descriptor(pool, "abc.M1");
  assert-equal(1, m1.descriptor-proto-oneof-decl.size);
  let oneof-decl = m1.descriptor-proto-oneof-decl.first;
  assert-equal("oneof_x", oneof-decl.oneof-descriptor-proto-name);
  assert-false(oneof-decl.oneof-descriptor-proto-options);
  let fields = m1.descriptor-proto-field;
  local method find-field (name)
          find-element(fields,
                       method (field)
                         field.field-descriptor-proto-name = name
                       end)
        end;
  assert-equal(5, fields.size);
  assert-false(field-descriptor-proto-oneof-index(find-field("before")));
  expect-equal(0, field-descriptor-proto-oneof-index(find-field("iii")));
  expect-equal(0, field-descriptor-proto-oneof-index(find-field("sss")));
  expect-equal(0, field-descriptor-proto-oneof-index(find-field("ggg")));
  assert-equal($field-descriptor-proto-type-type-group,
               field-descriptor-proto-type(find-field("ggg")));
  assert-equal(".abc.M1.Ggg", field-descriptor-proto-type-name(find-field("ggg")));
  assert-false(field-descriptor-proto-oneof-index(find-field("after")));
end test;

define test test-parse-google-unittest-proto ()
  let pool = make(<descriptor-pool>,
                  import-path: list(subdirectory-locator(test-data-directory(), "protos")));
  assert-no-errors(load-file(pool, "google/protobuf/unittest.proto"));
end test;
