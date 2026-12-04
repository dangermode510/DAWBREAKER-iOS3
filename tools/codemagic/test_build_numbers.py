"""Exercise release allocation using recorded App Store Connect response shapes."""
import contextlib
import importlib.util
import io
import os
from pathlib import Path
from unittest import TestCase, main, mock

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("asc", root / "codemagic/scripts/asc.py")
asc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(asc)


class BuildNumbers(TestCase):
    def choose(self, *pages, floor="1"):
        responses = []
        for i, versions in enumerate(pages):
            link = asc.API + "/v1/builds?page=2" if i + 1 < len(pages) else None
            responses.append((200, {"data": [{"attributes": {"version": v}} for v in versions],
                                    "links": {"next": link}}))
        with mock.patch.dict(os.environ, {"ASC_APP_ID": "app", "PROJECT_BUILD_NUMBER": "5000"}), \
             mock.patch.object(asc, "call", side_effect=responses), contextlib.redirect_stdout(io.StringIO()) as out:
            asc.next_build(floor)
        return int(out.getvalue())

    def test_all_uploaded_pages_and_retry(self):
        self.assertEqual(self.choose(["120"], ["235"]), 236)
        self.assertEqual(self.choose(["235"]), 236)
        self.assertEqual(self.choose(["236"]), 237)

    def test_floor_and_first_release(self):
        self.assertEqual(self.choose([]), 1)
        self.assertEqual(self.choose(["235"], floor="240"), 240)
        with self.assertRaises(SystemExit):
            self.choose([], floor="artifact_235")

    def test_workflow_ignores_ci_counter(self):
        workflow = (root / "codemagic.yaml").read_text()
        select = workflow.split("- name: Set the build number", 1)[1].split("- name:", 1)[0]
        self.assertNotIn("PROJECT_BUILD_NUMBER", select)
        self.assertIn('next-build "${DAWBREAKER_BUILD_NUMBER:-1}"', select)
        self.assertIn('echo "source_commit=$(git rev-parse HEAD)"', select)
        self.assertIn('$HOME/dawbreaker-build/build-info.txt', workflow)


if __name__ == "__main__":
    main()
