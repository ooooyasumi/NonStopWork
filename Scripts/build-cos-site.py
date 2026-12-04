"""Prepare the product page for ooooyasumi.com and list its public COS objects."""

import argparse
import hashlib
import json
import mimetypes
import plistlib
import re
from pathlib import Path
from urllib.parse import quote, urlsplit


PROJECT = Path(__file__).resolve().parent.parent
COS_ORIGIN = "https://web-resource-1372876299.cos.ap-guangzhou.myqcloud.com"
REFERENCES = re.compile(r"""(\b(?:src|href)\s*=\s*)(["'])(\./(?:assets|downloads)/[^"']+)\2""")


def prepare(site: Path, output: Path, version: str) -> None:
    objects = {}

    def public_reference(match):
        attr, delimiter, reference = match.groups()
        url = urlsplit(reference)
        relative = url.path.removeprefix("./")
        source = (site / relative).resolve()
        if not source.is_relative_to(site) or not source.is_file():
            raise ValueError(f"Missing site asset: {relative}")
        if relative not in objects:
            digest = hashlib.sha256(source.read_bytes()).hexdigest()
            if relative == "downloads/NonStopWork-macOS.dmg":
                name = f"NonStopWork-{version}-macOS.dmg"
                key = f"nonstopwork/releases/{version}/{name}"
                content_type = "application/x-apple-diskimage"
                disposition = f'attachment; filename="{name}"'
            elif relative.startswith("assets/"):
                key = f"nonstopwork/website-assets/{source.stem}-{digest[:12]}{source.suffix}"
                content_type = mimetypes.guess_type(source.name)[0]
                if not content_type or not content_type.startswith("image/"):
                    raise ValueError(f"Unrecognized site image: {relative}")
                disposition = "inline"
            else:
                raise ValueError(f"Unrecognized download: {relative}")
            objects[relative] = {
                "source": relative,
                "key": key,
                "sha256": digest,
                "size": source.stat().st_size,
                "content_type": content_type,
                "disposition": disposition,
            }
        public_url = COS_ORIGIN + "/" + quote(objects[relative]["key"], safe="/")
        if url.fragment:
            public_url += "#" + url.fragment
        return f"{attr}{delimiter}{public_url}{delimiter}"

    html = REFERENCES.sub(public_reference, (site / "index.html").read_text(encoding="utf-8"))
    public = output / "public"
    public.mkdir(parents=True, exist_ok=True)
    (public / "index.html").write_text(html, encoding="utf-8")
    (public / "site.css").write_bytes((site / "site.css").read_bytes())
    (output / "cos-objects.json").write_text(
        json.dumps(list(objects.values()), ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--site", type=Path, default=PROJECT / "build/website")
    parser.add_argument("--output", type=Path, default=PROJECT / "build/website-cos")
    args = parser.parse_args()
    with (PROJECT / "Resources/Info.plist").open("rb") as info:
        version = plistlib.load(info)["CFBundleShortVersionString"]
    prepare(args.site.resolve(), args.output.resolve(), version)
