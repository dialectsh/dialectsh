#!/bin/sh
# SPDX-License-Identifier: MIT
# dsh tests: t/dsh/run.sh [dsh]. Every line must say ok. Language: spec/10-dsh.md
H=$(realpath "$(dirname "$0")/../..")
D=${1:-$H/build/dsh}
case $D in /*) ;; *) D=$PWD/$D;; esac
T=$(mktemp -d) || exit 1
bad=0
cd "$T" || exit 1

. "$H/t/dsh/helpers.sh"
. "$H/t/dsh/cases/01-language.sh"
. "$H/t/dsh/cases/02-commands.sh"
. "$H/t/dsh/cases/03-blocks.sh"
. "$H/t/dsh/cases/04-functions-and-scope.sh"
. "$H/t/dsh/cases/05-numbers-and-types.sh"
. "$H/t/dsh/cases/06-errors-and-control.sh"
. "$H/t/dsh/cases/07-collections-and-strings.sh"
. "$H/t/dsh/cases/08-arithmetic-and-formatting.sh"
. "$H/t/dsh/cases/09-dates-csv-and-jobs.sh"
. "$H/t/dsh/cases/10-lambdas-and-conversions.sh"
. "$H/t/dsh/cases/11-strings-and-syntax.sh"
. "$H/t/dsh/cases/12-blocks-and-diagnostics.sh"
. "$H/t/dsh/cases/13-runtime-errors.sh"
. "$H/t/dsh/cases/14-traces.sh"
. "$H/t/dsh/cases/15-check.sh"
. "$H/t/dsh/cases/16-templates-and-limits.sh"
. "$H/t/dsh/cases/17-diagnostics.sh"
. "$H/t/dsh/cases/18-script-habits.sh"
. "$H/t/dsh/cases/19-examples.sh"
. "$H/t/dsh/cases/20-cli.sh"
. "$H/t/dsh/cases/21-jobs.sh"
. "$H/t/dsh/cases/22-files.sh"
. "$H/t/dsh/cases/23-data.sh"

rm -rf "$T"
exit $bad
