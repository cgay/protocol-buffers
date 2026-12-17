Module: protocol-buffers-test-suite
Synopsis: Compare the descriptor pool's output with protoc's.

// test-data/golden has, for each test-data/protos/google/protobuf/X.proto, the
// descriptor set protoc writes for it with --include_imports (see
// tools/make-golden-descriptors.sh). Loading X.proto into a descriptor pool
// must produce exactly the same bytes.

define function golden-names () => (names :: <seq>)
  let names = make(<vector*>);
  do-directory(method (directory, name, type)
                 if (type == #"file" & ends-with?(name, ".binpb"))
                   add!(names, copy-seq(name, end: name.size - ".binpb".size));
                 end;
               end,
               subdirectory-locator(test-data-directory(), "golden"));
  sort(names)
end function;

// Return #f if `name`.proto matches its golden descriptor set, or a string
// describing the first difference.
define function check-golden (name :: <string>) => (problem :: false-or(<string>))
  let golden-file = file-locator(subdirectory-locator(test-data-directory(), "golden"),
                                 concat(name, ".binpb"));
  let theirs = parse-message(<file-descriptor-set>, read-file-bytes(golden-file));
  let pool = make(<descriptor-pool>,
                  import-path: list(subdirectory-locator(test-data-directory(), "protos")));
  let file = load-file(pool, concat("google/protobuf/", name, ".proto"));
  let ours = file-descriptor-set(pool, list(file));
  let their-files = theirs.file-descriptor-set-file;
  let our-files = ours.file-descriptor-set-file;
  block (return)
    if (their-files.size ~= our-files.size)
      return(sformat("%d files, expected %d", our-files.size, their-files.size));
    end;
    for (our-file in our-files, their-file in their-files)
      let our-bytes = serialize-message(our-file);
      let their-bytes = serialize-message(their-file);
      if (our-bytes ~= their-bytes)
        // Save our version for debugging with protoc --decode.
        let out = file-locator(test-temp-directory(),
                               concat(name, "-", locator-name(as(<file-locator>,
                                                    our-file.file-descriptor-proto-name)),
                                      ".binpb"));
        write-file-bytes(out, our-bytes);
        return(sformat("%s differs (ours: %s)",
                       our-file.file-descriptor-proto-name, out));
      end;
    end;
    #f
  end
end function;

define test test-golden-descriptor-sets ()
  let names = golden-names();
  assert-true(names.size > 20);
  for (name in names)
    let problem
      = block ()
          check-golden(name)
        exception (err :: <protocol-buffer-error>)
          sformat("error: %s", err)
        end;
    expect-false(problem, name);
  end;
end test;
