#!/bin/bash
#SBATCH --job-name=oregon-vpd
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --time=24:00:00
#SBATCH --mem=9000m
#SBATCH --output=oregon-vpd-%j.out

set -euo pipefail
cd "${SLURM_SUBMIT_DIR:-$PWD}"

# Use the same modules for setup, prepare and fit.
module purge
if [[ -n "${R_DEP_MODULES:-}" ]]; then
    read -r -a dep_modules <<< "$R_DEP_MODULES"
    module load "${dep_modules[@]}"
fi
module load "${R_MODULE:-r/4.5.0}"

# The audit needs no setup. Other stages check packages automatically.
stage=audit
args=("$@")
for ((i = 0; i + 1 < ${#args[@]}; i += 2)); do
    if [[ "${args[i]}" == --stage ]]; then
        stage="${args[i+1]}"
    fi
done

case "$stage" in
    setup|prepare|fit|all)
        # Install a newer Rcpp first if needed, before building units and sf.
        Rscript --vanilla -e '
setwd("/nas/longleaf/home/achakaro/OregonProj/")
lib <- file.path(".R-library", R.version$platform, as.character(getRversion()))
dir.create(lib, recursive = TRUE, showWarnings = FALSE)
lib <- normalizePath(lib, mustWork = TRUE)
.libPaths(c(lib, .libPaths()))

rcpp <- tryCatch(packageVersion("Rcpp"), error = function(e) NULL)
if (!requireNamespace("sf", quietly = TRUE) &&
    (is.null(rcpp) || rcpp < "1.1.0")) {
  install.packages("Rcpp", lib = lib,
                   repos = Sys.getenv("OREGON_R_REPO", "https://cloud.r-project.org"))
  stopifnot(packageVersion("Rcpp", lib.loc = lib) >= "1.1.0")
}
'
        # Start a fresh R session so it picks up the newer project Rcpp.
        if [[ "$stage" != setup ]]; then
            Rscript --vanilla OregonVPD.R --stage setup
        fi
        ;;
esac

exec Rscript --vanilla OregonVPD.R "$@"
