"""Extract one file of a Debian package (.deb), without dpkg.
Usage: python debfile.py package.deb usr/share/doc/x/copyright destination"""
import io, sys, tarfile

deb, name, dest = sys.argv[1:]
data = open(deb, "rb").read()
if data[:8] != b"!<arch>\n":
    sys.exit(f"{deb} is not a .deb")
# A .deb is an ar archive: 60-byte headers, contents padded to an even size.
pos = 8
while pos < len(data):
    member, size = data[pos:pos + 16].decode().strip().rstrip("/"), int(data[pos + 48:pos + 58])
    pos += 60
    if member.startswith("data.tar"):
        with tarfile.open(fileobj=io.BytesIO(data[pos:pos + size])) as t:
            content = t.extractfile("./" + name)  # KeyError if it is missing
            open(dest, "wb").write(content.read())
        break
    pos += size + size % 2
else:
    sys.exit(f"No data in {deb}")
