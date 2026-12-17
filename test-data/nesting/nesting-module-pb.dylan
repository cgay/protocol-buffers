Module: dylan-user
Synopsis: Code generated for package "nesting" by pbgen.

define module nesting
  use common-dylan;
  use byte-vector, import: { <byte-vector> };
  use protocol-buffers-codegen-support;
  use google-protobuf;

  export
    <person>,
    person-name,
    person-name-setter,
    has-person-name?,
    clear-person-name,
    person-phones,
    person-phones-setter,
    clear-person-phones,
    person-phone,
    person-phone-setter,
    has-person-phone?,
    clear-person-phone,
    person-type,
    person-type-setter,
    has-person-type?,
    clear-person-type,
    add-person-phones,
    <person-phone-number>,
    person-phone-number-number,
    person-phone-number-number-setter,
    has-person-phone-number-number?,
    clear-person-phone-number-number,
    person-phone-number-type,
    person-phone-number-type-setter,
    has-person-phone-number-type?,
    clear-person-phone-number-type,
    <person-phone-number-phone-type>,
    $person-phone-number-phone-type-mobile,
    $person-phone-number-phone-type-home,
    $person-phone-number-phone-type-work;
end module nesting;
