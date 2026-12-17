Module: dylan-user
Synopsis: Core definitions needed by google.protobuf generated code.


// Names that should be re-exported from the protocol-buffers module.
define module protocol-buffers-base-public
  create
    <protocol-buffer-object>,
    <protocol-buffer-enum>,
    <protocol-buffer-message>,
    <int32>, <uint32>, <int64>, <uint64>,
    <sint32>, <sint64>, <fixed32>, <fixed64>, <sfixed32>, <sfixed64>,
    // TODO: remove this after moving descriptor-name methods out of
    // google-protobuf module
    enum-value-name,
    // Used by generated code.
    enum-value,
    enum-value-to-enum,
    enum-value-or-unknown;
end module;

// Names that should not be reexported from the protocol-buffers module.
define module protocol-buffers-base-private
  create
    $max-field-number,
    store,

    // Used by generated serialization code.
    $unset,
    <unset>,
    %collect-missing-fields,
    %integer-default,
    %bytes-default,
    %double-default,
    %write-known-fields,
    %read-known-field,
    <wire-output>,
    <wire-input>,
    $wire-type-varint,
    $wire-type-i64,
    $wire-type-len,
    $wire-type-sgroup,
    $wire-type-egroup,
    $wire-type-i32,
    check-wire-type,
    write-tag,
    write-int32, write-int64, write-uint32, write-uint64,
    write-sint32, write-sint64, write-bool, write-enum,
    write-fixed32, write-fixed64, write-sfixed32, write-sfixed64,
    write-float, write-double, write-string, write-bytes-field,
    write-message, write-group, write-packed,
    read-int32, read-int64, read-uint32, read-uint64,
    read-sint32, read-sint64, read-bool,
    read-fixed32, read-fixed64, read-sfixed32, read-sfixed64,
    read-float, read-double, read-string, read-bytes-field,
    read-message, read-group, read-packed;
end module;

define module protocol-buffers-codegen-support
  use protocol-buffers-base-public, export: all;
  use protocol-buffers-base-private, export: all;
end module;
