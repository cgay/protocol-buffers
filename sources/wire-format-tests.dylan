Module: protocol-buffers-test-suite

// https://protobuf.dev/programming-guides/encoding/

define function bytes (#rest bytes) => (v :: <byte-vector>)
  let v = make(<byte-vector>, size: bytes.size);
  for (b in bytes, i from 0)
    v[i] := b;
  end;
  v
end function;

// Call `writer` on a fresh <wire-output> and return the bytes written.
define function encode-with (writer :: <function>, value) => (v :: <byte-vector>)
  let out = make(<wire-output>);
  writer(out, value);
  wire-output-contents(out)
end function;

// Call `reader` on a <wire-input> over `bytes` and check that it consumed
// them all.
define function decode-with (reader :: <function>, bytes :: <byte-vector>)
  let in = make(<wire-input>, bytes: bytes);
  let value = reader(in);
  assert-equal(bytes.size, in.wire-input-position,
               "decoder consumed all the bytes");
  value
end function;

define constant $ten-byte-minus-one
  = #[#xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #x01];

define test test-make-wire-tag ()
  assert-equal(#b1_000, make-wire-tag(1, $wire-type-varint));
  assert-equal(#b1_001, make-wire-tag(1, $wire-type-i64));
  assert-equal(#b111_101, make-wire-tag(7, $wire-type-i32));
  assert-equal(#b11111111_010, make-wire-tag(255, $wire-type-len));
end test;

define test test-varint ()
  let max-uint64 = big--($two^64, 1);
  for (item in list(list(0, bytes(0)),
                    list(1, bytes(1)),
                    list(127, bytes(#x7F)),
                    list(128, bytes(#x80, #x01)),
                    list(150, bytes(#x96, #x01)),
                    list(300, bytes(#xAC, #x02)),
                    list(86942, bytes(#x9E, #xA7, #x05)),
                    list($max-int,
                         bytes(#xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #x1F)),
                    list(big-^(2, 63),
                         bytes(#x80, #x80, #x80, #x80, #x80, #x80, #x80, #x80, #x80, #x01)),
                    list(max-uint64, apply(bytes, $ten-byte-minus-one))))
    let (n, encoded) = apply(values, item);
    assert-equal(encoded, encode-with(write-varint, n), sformat("encode %d", n));
    assert-equal(n, decode-with(read-varint, encoded), sformat("decode %d", n));
  end;
end test;

define test test-varint-errors ()
  // Truncated
  assert-signals(<wire-format-error>, decode-with(read-varint, bytes(#x80)));
  // 11 bytes
  assert-signals(<wire-format-error>,
                 decode-with(read-varint,
                             bytes(#xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF,
                                   #xFF, #xFF, #x01)));
  assert-signals(<protocol-buffer-error>, encode-with(write-varint, -1));
  assert-signals(<protocol-buffer-error>, encode-with(write-varint, $two^64));
end test;

define test test-int32 ()
  for (item in list(list(0, bytes(0)),
                    list(1, bytes(1)),
                    list(150, bytes(#x96, #x01)),
                    list(-1, apply(bytes, $ten-byte-minus-one)),
                    list($max-int32, bytes(#xFF, #xFF, #xFF, #xFF, #x07)),
                    list($min-int32,
                         bytes(#x80, #x80, #x80, #x80, #xF8, #xFF, #xFF, #xFF, #xFF, #x01))))
    let (n, encoded) = apply(values, item);
    assert-equal(encoded, encode-with(write-int32, n), sformat("encode %d", n));
    assert-equal(n, decode-with(read-int32, encoded), sformat("decode %d", n));
  end;
end test;

define test test-int64 ()
  for (item in list(list(0, bytes(0)),
                    list(-1, apply(bytes, $ten-byte-minus-one)),
                    list($max-int64,
                         bytes(#xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #x7F)),
                    list($min-int64,
                         bytes(#x80, #x80, #x80, #x80, #x80, #x80, #x80, #x80, #x80, #x01))))
    let (n, encoded) = apply(values, item);
    assert-equal(encoded, encode-with(write-int64, n), sformat("encode %d", n));
    assert-equal(n, decode-with(read-int64, encoded), sformat("decode %d", n));
  end;
end test;

define test test-uint32-and-uint64 ()
  assert-equal(bytes(#xFF, #xFF, #xFF, #xFF, #x0F), encode-with(write-uint32, $max-uint32));
  assert-equal($max-uint32, decode-with(read-uint32, bytes(#xFF, #xFF, #xFF, #xFF, #x0F)));
  assert-equal(apply(bytes, $ten-byte-minus-one), encode-with(write-uint64, $max-uint64));
  assert-equal($max-uint64, decode-with(read-uint64, apply(bytes, $ten-byte-minus-one)));
  // An int32 -1 read as uint32 is truncated to 32 bits.
  assert-equal($max-uint32, decode-with(read-uint32, apply(bytes, $ten-byte-minus-one)));
end test;

define constant $zigzag-32-bit-test-cases
  = #(#(0, 0),
      #(-1, 1),
      #(1, 2),
      #(-2, 3),
      #(2147483647, 4294967294),
      #(-2147483648, 4294967295));

define test test-zigzag-encode-32 ()
  for (item in $zigzag-32-bit-test-cases)
    let (orig, encoded) = apply(values, item);
    assert-equal(encoded, zigzag-encode-32(orig), sformat("zigzag-encode-32(%=)", orig));
    assert-equal(orig, zigzag-decode-32(encoded), sformat("zigzag-decode-32(%=)", encoded));
  end;
end test;

define test test-zigzag-encode-64 ()
  for (item in concat($zigzag-32-bit-test-cases,
                      list(list(34359738368, 68719476736),  // 2 ^ 35
                           list(-34359738368, 68719476735), // -(2 ^ 35)
                           list($max-int64, big--($two^64, 2)),
                           list($min-int64, big--($two^64, 1)))))
    let (orig, encoded) = apply(values, item);
    assert-equal(encoded, zigzag-encode-64(orig), sformat("zigzag-encode-64(%=)", orig));
    assert-equal(orig, zigzag-decode-64(encoded), sformat("zigzag-decode-64(%=)", encoded));
  end;
end test;

define test test-sint32-and-sint64 ()
  assert-equal(bytes(#x03), encode-with(write-sint32, -2));
  assert-equal(-2, decode-with(read-sint32, bytes(#x03)));
  assert-equal(apply(bytes, $ten-byte-minus-one), encode-with(write-sint64, $min-int64));
  assert-equal($min-int64, decode-with(read-sint64, apply(bytes, $ten-byte-minus-one)));
end test;

define test test-fixed ()
  assert-equal(bytes(1, 0, 0, 0), encode-with(write-fixed32, 1));
  assert-equal(bytes(#xFF, #xFF, #xFF, #xFF), encode-with(write-sfixed32, -1));
  assert-equal(-1, decode-with(read-sfixed32, bytes(#xFF, #xFF, #xFF, #xFF)));
  assert-equal($max-uint32, decode-with(read-fixed32, bytes(#xFF, #xFF, #xFF, #xFF)));
  let all-ones = bytes(#xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF, #xFF);
  assert-equal(all-ones, encode-with(write-fixed64, $max-uint64));
  assert-equal($max-uint64, decode-with(read-fixed64, all-ones));
  assert-equal(all-ones, encode-with(write-sfixed64, -1));
  assert-equal(-1, decode-with(read-sfixed64, all-ones));
  assert-equal($min-int64,
               decode-with(read-sfixed64, bytes(0, 0, 0, 0, 0, 0, 0, #x80)));
end test;

define test test-float-and-double ()
  assert-equal(bytes(0, 0, #x80, #x3F), encode-with(write-float, 1.0s0));
  assert-equal(1.0s0, decode-with(read-float, bytes(0, 0, #x80, #x3F)));
  assert-equal(bytes(0, 0, #x80, #xBF), encode-with(write-float, -1.0s0));
  assert-equal(bytes(0, 0, 0, 0, 0, 0, #xF0, #x3F), encode-with(write-double, 1.0d0));
  assert-equal(1.0d0, decode-with(read-double, bytes(0, 0, 0, 0, 0, 0, #xF0, #x3F)));
  assert-equal(bytes(#x18, #x2D, #x44, #x54, #xFB, #x21, #x09, #x40),
               encode-with(write-double, 3.141592653589793d0));
  assert-equal(3.141592653589793d0,
               decode-with(read-double,
                           bytes(#x18, #x2D, #x44, #x54, #xFB, #x21, #x09, #x40)));
end test;

define test test-string-and-bytes ()
  let encoded = bytes(#x07, #x74, #x65, #x73, #x74, #x69, #x6E, #x67);
  assert-equal(encoded, encode-with(write-string, "testing"));
  assert-equal("testing", decode-with(read-string, encoded));
  assert-equal(bytes(3, 1, 2, 3), encode-with(write-bytes-field, bytes(1, 2, 3)));
  assert-equal(bytes(1, 2, 3), decode-with(read-bytes-field, bytes(3, 1, 2, 3)));
  // Length runs past the end.
  assert-signals(<wire-format-error>, decode-with(read-string, bytes(5, 1, 2)));
end test;

define test test-read-tag ()
  let in = make(<wire-input>, bytes: bytes(#x08, #x96, #x01));
  let (field-number, wire-type) = read-tag(in);
  assert-equal(1, field-number);
  assert-equal($wire-type-varint, wire-type);
  assert-equal(150, read-int32(in));
  assert-false(read-tag(in));
  // Field number 0 is invalid.
  assert-signals(<wire-format-error>,
                 read-tag(make(<wire-input>, bytes: bytes(#x00))));
end test;

// Serialize the FileDescriptorProto for descriptor.proto, parse it back and
// check that re-serializing gives the same bytes.
define test test-round-trip-descriptor-proto ()
  remove-all-keys!($descriptors); // other tests parse descriptor.proto too.
  let file = parse-file(test-data-file("descriptor.proto"));
  let bytes1 = serialize-message(file);
  assert-true(bytes1.size > 1000);
  let file2 = parse-message(<file-descriptor-proto>, bytes1);
  assert-equal(file.file-descriptor-proto-package, file2.file-descriptor-proto-package);
  assert-equal(file.file-descriptor-proto-syntax, file2.file-descriptor-proto-syntax);
  assert-equal(size(file.file-descriptor-proto-message-type),
               size(file2.file-descriptor-proto-message-type));
  let bytes2 = serialize-message(file2);
  assert-equal(bytes1, bytes2);
end test;

// Unknown fields are kept and re-emitted.
define test test-unknown-fields ()
  // Field 1 (name) = "a", then unknown field 99 (varint 150), then unknown
  // field 100 (length-delimited "xy").
  let input = bytes(#x0A, #x01, #x61,
                    #x98, #x06, #x96, #x01,
                    #xA2, #x06, #x02, #x78, #x79);
  let msg = parse-message(<file-descriptor-proto>, input);
  assert-equal("a", msg.file-descriptor-proto-name);
  assert-equal(input, serialize-message(msg));
end test;

// A proto2 bool field set to false is distinguishable from unset and is
// serialized.
define test test-bool-presence ()
  let options = make(<field-options>);
  assert-false(has-field-options-packed?(options));
  assert-false(options.field-options-packed);
  assert-equal(bytes(), serialize-message(options));
  options.field-options-packed := #f;
  assert-true(has-field-options-packed?(options));
  assert-equal(bytes(#x10, #x00), serialize-message(options));
  let options2 = parse-message(<field-options>, bytes(#x10, #x01));
  assert-true(has-field-options-packed?(options2));
  assert-true(options2.field-options-packed);
end test;

// Merging: singular scalars are overwritten and repeated fields appended.
define test test-merge ()
  let msg = parse-message(<file-descriptor-proto>,
                          bytes(#x0A, #x01, #x61,  // name = "a"
                                #x1A, #x01, #x78,  // dependency += "x"
                                #x0A, #x01, #x62,  // name = "b"
                                #x1A, #x01, #x79)); // dependency += "y"
  assert-equal("b", msg.file-descriptor-proto-name);
  assert-equal(#["x", "y"], as(<vector>, msg.file-descriptor-proto-dependency));
end test;
