import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[2] / "site" / "scripts"


def test_a_site_page_at_a_redirected_address_fails_the_build(tmp_path):
    bun = shutil.which("bun")
    if bun is None:
        pytest.skip("needs bun")

    def check():
        code = f"import {{ checkRedirects }} from '{SCRIPTS}/redirects.ts'; checkRedirects(new URL('file://{tmp_path}/'))"
        return subprocess.run([bun, "-e", code], check=False, capture_output=True, text=True)

    assert check().returncode == 0
    page = tmp_path / "docs" / "using" / "stats.mdx"
    page.parent.mkdir(parents=True)
    page.write_text("")
    refused = check()
    assert refused.returncode != 0 and "docs/using/stats.mdx" in refused.stderr
