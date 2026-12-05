import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

target, source = map(Path, sys.argv[1:])
with ZipFile(target, "w", compression=ZIP_DEFLATED, compresslevel=1) as archive:
    for file in source.rglob("*"):
        if file.is_file():
            archive.write(file, file.relative_to(source))
