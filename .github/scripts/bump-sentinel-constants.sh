# shellcheck shell=bash
# Names that more than one bump-sentinel script reads. Sourced, never run.
#
# Usage: source "${here}/bump-sentinel-constants.sh"
# Defines: context, label, model_gate, sweep_gate, dependency_bots.
#   context          the commit status context, which is also the check name
#                    that a repository requires.
#   label            the label of a pull request the model could not review.
#   model_gate       the gate name of a veto of the model; the status
#                    description of that veto starts with "${model_gate}: ".
#   sweep_gate       the same for a veto of the sweep.
#   dependency_bots  the GitHub apps whose pull requests the workflow reviews,
#                    by app name; their logins are "NAME[bot]" and, in a search
#                    by author, "app/NAME".
# The workflow cannot source this file in the expressions of its gate 0 step and
# of its status step, so they hold the context and the two logins as literals.
# shellcheck disable=SC2034 # each script that sources this file uses some of the names
context='bump-sentinel / verdict'
label='bump-sentinel:unreviewed'
model_gate='Verdict, model review'
sweep_gate='The sweep'
dependency_bots=(dependabot renovate)
