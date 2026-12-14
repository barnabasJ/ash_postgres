# Agent guidelines for this fork

Follow upstream AshPostgres development and contribution guidelines, including
automated tests and `mix check` before submission
(application-only testing is not sufficient):
https://github.com/ash-project/.github/blob/main/CONTRIBUTING.md

Publish changes only to barnabasJ/ash_postgres, this owner-controlled fork.
Use `--repo barnabasJ/ash_postgres` explicitly for every `gh pr` command;
never rely on repository inference.
Never open a pull request, including a draft, against the upstream repository
ash-project/ash_postgres: agents acting with the owner's credentials are still
agents, and this fork's authority does not authorize upstream submission.
Prepare a branch and summary so the human repository owner can open the
upstream pull request. The existing developer story documents are retained;
any pre-upstream cleanup is decided by the human repository owner.
