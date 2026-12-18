{ lib, bash }:
library: ''
  collection: Games
  directories: ${library}
  regex: ^${lib.escapeRegex library}/([^/]+)/\1\.sh$
  launch: systemd-run --user --scope --collect --quiet --slice=app.slice --description={file.basename} -- ${lib.getExe bash} "{file.path}"
  workdir: {file.dir}
''
