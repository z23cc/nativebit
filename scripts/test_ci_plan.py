import subprocess
import unittest

import ci_plan

SHA = "0123456789abcdef"
ALL = ci_plan.job_ids()


def github(jobs, *, name="NativeBit-candidate", branch="verify/stack-0123456", files=(ci_plan.STARTER,), behind=0):
    def api(path):
        if path.startswith("actions/runs?"):
            return {"workflow_runs": [{"id": 1, "name": name, "head_branch": branch, "head_sha": "c"}]}
        if path.startswith("compare/"):
            return {"ahead_by": 1, "behind_by": behind, "files": [{"filename": f} for f in files]}
        return {"jobs": [{"name": n, "conclusion": c} for n, c in jobs]}

    return api


GREEN = [(f"{name} (x)", "success") for name in ALL]


class PlanTests(unittest.TestCase):
    def test_landed_candidate_leaves_only_the_portable_packages_on_macos(self):
        self.assertEqual(ci_plan.plan("push", SHA, "", github(GREEN)), (list(ci_plan.CORE), ["macos-latest"]))

    def test_a_failed_or_skipped_part_runs_again_everywhere(self):
        for result in ("failure", "skipped", None):
            jobs = [*GREEN, ("core-check (y)", result), ("macos-host (y)", result)]
            planned, systems = ci_plan.plan("push", SHA, "", github(jobs))
            self.assertEqual(set(planned), {*ci_plan.CORE, "macos-host"})
            self.assertEqual(systems, list(ci_plan.SYSTEMS))

    def test_a_trial_run_does_not_count(self):
        jobs = [(n.replace("windows-host (", "windows-host trial ("), c) for n, c in GREEN]
        self.assertIn("windows-host", ci_plan.plan("push", SHA, "", github(jobs))[0])

    def test_only_a_run_of_this_exact_commit_counts(self):
        for other in (
            {"name": "check"},
            {"branch": "verify/stack-7654321"},
            {"files": (ci_plan.STARTER, "README.md")},
            {"behind": 1},
        ):
            self.assertEqual(ci_plan.plan("push", SHA, "", github(GREEN, **other)), (ALL, list(ci_plan.SYSTEMS)))

    def test_no_answer_from_github_runs_everything(self):
        def api(path):
            raise subprocess.CalledProcessError(1, "gh")

        self.assertEqual(ci_plan.plan("push", SHA, "", api), (ALL, list(ci_plan.SYSTEMS)))

    def test_candidates_and_pull_requests(self):
        two = list(ci_plan.SYSTEMS[:2])
        self.assertEqual(ci_plan.plan("workflow_dispatch", SHA, ""), (ALL, two))
        self.assertEqual(ci_plan.plan("workflow_dispatch", SHA, "windows-host"), (["windows-host"], two))
        self.assertEqual(ci_plan.plan("workflow_dispatch", SHA, "core-check macos-core")[1], list(ci_plan.SYSTEMS))
        self.assertEqual(ci_plan.plan("pull_request", SHA, "", github(GREEN)), (ALL, list(ci_plan.SYSTEMS)))


if __name__ == "__main__":
    unittest.main()
