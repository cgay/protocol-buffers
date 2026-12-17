Module: dylan-user

// These modules are defined in a separate file so that they can depend on the
// google-protobuf module that is part of the generated code. That is, the
// google-protobuf module definition must be in a separate (generated) file and
// must precede this file in the LID.

define module protocol-buffers-impl
  use protocol-buffers;
  use protocol-buffers-base-private;
  use google-protobuf;

  use bit-vector;
  use byte-vector,
    import: { <byte>, <byte-vector>, copy-bytes };
  use dylan-extensions,
    import: { decode-single-float, encode-single-float,
              decode-double-float, encode-double-float };
  use date;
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
  use machine-words,
    import: { $machine-word-size, <machine-word> };
  use print;                    // print[ing]-object
  use standard-io;
  use streams;
  use strings;
  use threads,
    import: { dynamic-bind };
  use uncommon-dylan,
    exclude: { format-out };
  use uncommon-utils;

  export
    $max-int32,
    $max-int64,
    $max-uint32,
    $max-uint64,
    $min-int32,
    $min-int64,
    $two^64,
    make-wire-tag,
    read-tag,
    read-varint,
    wire-output-contents,
    wire-input-position,
    write-varint,
    zigzag-decode-32,
    zigzag-decode-64,
    zigzag-encode-32,
    zigzag-encode-64,

    // Lexer (probably don't need most of these)
    <boolean-token>,
    <comment-token>,
    <identifier-token>,
    <lexer-error>,
    <lexer>,
    <number-token>,
    <punctuation-token>,
    <reserved-word-token>,
    <string-token>,
    <token>,
    <whitespace-token>,
    read-token,
    token-column,
    token-line,
    token-text,
    token-value,

    // IDL parser
    $syntax-proto2,
    $syntax-proto3,
    <parser>,
    parser-attached-comments,
    c-escape,
    c-unescape,
    consume-token,
    json-name,
    map-entry-name,
    parse-file,
    parse-file-stream,
    parse-file-descriptor,
    parse-message-decl,
    parse-uninterpreted-option-name,

    // Float text
    decimal-text-to-double,
    format-double-g,
    simple-dtoa,
    simple-ftoa,

    // Utilities
    camel-to-kebob,
    debug,
    default-value-expression,
    *pool*,
    dylan-class-name,
    dylan-name,
    token-comments;
end module;
