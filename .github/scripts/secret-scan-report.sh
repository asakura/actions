#!/usr/bin/env bash
# Write the body of the failure issue for a failed full-history scan: for
# each scanner, its findings, or that it failed before finishing or did not
# run, then the advice to rotate when there is a finding.
#
# Usage: secret-scan-report.sh
# Env:
#   GITLEAKS_OUTCOME     outcome of the gitleaks step.
#   GITLEAKS_FINDINGS    file with gitleaks' finding lines; may be missing.
#   TRUFFLEHOG           true when trufflehog was asked for, else false.
#   TRUFFLEHOG_OUTCOME   outcome of the trufflehog step.
#   TRUFFLEHOG_FINDINGS  file with trufflehog's finding lines; may be missing.
#   MAX_FINDINGS         most findings listed per scanner; the rest are
#                        counted and left to the run log.
#   GITHUB_OUTPUT        file receiving the outputs.
# Outputs:
#   report  the Markdown text.
# A step outcome is success, failure, cancelled or skipped. A findings file
# is missing when its scan step did not run.
set -euo pipefail

: "${GITLEAKS_OUTCOME:?GITLEAKS_OUTCOME is required}"
: "${GITLEAKS_FINDINGS:?GITLEAKS_FINDINGS is required}"
: "${TRUFFLEHOG:?TRUFFLEHOG is required}"
: "${TRUFFLEHOG_OUTCOME:?TRUFFLEHOG_OUTCOME is required}"
: "${TRUFFLEHOG_FINDINGS:?TRUFFLEHOG_FINDINGS is required}"
: "${MAX_FINDINGS:?MAX_FINDINGS is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

# Prints, as Markdown, what the scanner $1 found, from its step outcome $2
# and its findings file $3.
describe() {
    local tool=$1 outcome=$2 findings=$3
    local total
    case ${outcome} in
        success)
            echo "${tool} found nothing."
            ;;
        failure)
            if [[ -s ${findings} ]]; then
                total=$(wc -l <"${findings}")
                echo "${tool} found:"
                echo
                head -n "${MAX_FINDINGS}" "${findings}"
                if [[ ${total} -gt ${MAX_FINDINGS} ]]; then
                    echo "- and $((total - MAX_FINDINGS)) more in the run log"
                fi
            else
                echo "${tool} failed before finishing the scan; see the run log."
            fi
            ;;
        *)
            echo "${tool} did not run because an earlier step failed; see the run log."
            ;;
    esac
}

report=$(describe gitleaks "${GITLEAKS_OUTCOME}" "${GITLEAKS_FINDINGS}")
if [[ ${TRUFFLEHOG} == true ]]; then
    report+=$'\n\n'$(describe trufflehog "${TRUFFLEHOG_OUTCOME}" "${TRUFFLEHOG_FINDINGS}")
fi
if [[ -s ${GITLEAKS_FINDINGS} || -s ${TRUFFLEHOG_FINDINGS} ]]; then
    report+=$'\n\n'"Treat every finding as compromised: rotate the credential first; removing it from history is not enough."
fi

delimiter="report_$(openssl rand -hex 16)"
printf 'report<<%s\n%s\n%s\n' "${delimiter}" "${report}" "${delimiter}" |
    tee -a "${GITHUB_OUTPUT}"
