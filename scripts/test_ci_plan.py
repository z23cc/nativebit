import subprocess
import unittest

import check_core_semantic_purity as purity
import ci_plan
import local_ci

SHA = "0123456789abcdef"
ALL = ci_plan.job_ids()


def github(jobs, *, name="NativeBit-candidate", branch="verify/stack-0123456", files=(ci_plan.STARTER,), behind=0, local=()):
    def api(path):
        if path == f"commits/{SHA}/status":
            return {"statuses": [{"context": name, "state": state} for name, state in local]}
        if path.startswith("actions/runs?"):
            return {"workflow_runs": [{"id": 1, "name": name, "head_branch": branch, "head_sha": "c"}]}
        if path.startswith("compare/"):
            return {"ahead_by": 1, "behind_by": behind, "files": [{"filename": f} for f in files]}
        return {"jobs": [{"name": n, "conclusion": c} for n, c in jobs]}

    return api


GREEN = [(f"{name} (x)", "success") for name in ALL]
ON_MAC = [(f"local/{name}", "success") for name in local_ci.JOBS]


class PlanTests(unittest.TestCase):
    def test_landed_candidate_leaves_only_the_portable_packages_on_macos(self):
        self.assertEqual(ci_plan.plan("push", SHA, "", github(GREEN)), (list(ci_plan.CORE), ["macos-latest"]))

    def test_nothing_is_left_after_a_candidate_and_a_mac(self):
        jobs = [part for part in GREEN if part[0].split()[0] not in ("macos-tools", "macos-webkit")]
        self.assertEqual(ci_plan.plan("push", SHA, "", github(jobs, local=ON_MAC))[0], [])

    def test_a_mac_answers_only_for_its_own_part(self):
        planned, systems = ci_plan.plan("push", SHA, "", github([], local=ON_MAC))
        self.assertEqual(set(planned), set(ALL) - {"macos-tools", "macos-webkit"})
        self.assertEqual(systems, list(ci_plan.SYSTEMS[:2]))
        for other in ([("local/macos-tools", "failure")], [("other/macos-tools", "success")]):
            self.assertIn("macos-tools", ci_plan.plan("push", SHA, "", github([], local=other))[0])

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


class LocalTests(unittest.TestCase):
    def test_each_package_is_in_one_half(self):
        one, two = purity.halves().values()
        self.assertEqual(sorted(one + two), sorted(purity.package_id(pkg) for pkg in purity.PURE_PACKAGES))

    def test_every_step_of_the_local_jobs_can_be_read(self):
        text = local_ci.WORKFLOW.read_text(encoding="utf-8")
        parts = local_ci.releases(text)
        self.assertEqual([part["targets"] for part in parts], ["wasm wasm-gc js", "native", "native"])
        made = ["steps.pure.outputs.paths", "steps.pure.outputs.tests", "steps.pure.outputs[matrix.tests]"]
        values = {**local_ci.MACOS, **dict.fromkeys(made, "a b"), "matrix.targets": "js"}
        for job in local_ci.JOBS:
            _, found = local_ci.steps(job, text)
            run = [step for step in found if "if" not in step or local_ci.RUNS_ON_MACOS[step["if"]]]
            self.assertGreater(len(run), 1)
            for step in run:
                self.assertNotIn("${{", local_ci.fill(step["run"], values))
                self.assertNotIn("verify_clipboard", step["run"])


if __name__ == "__main__":
    unittest.main()
