#!/bin/bash
#SBATCH --job-name=oregon-vpd
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --time=24:00:00
#SBATCH --mem=9000m
#SBATCH --output=oregon-vpd-%j.out

set -euo pipefail
cd "${SLURM_SUBMIT_DIR:-$PWD}"

# Set R_MODULE before sbatch if your Longleaf R module needs a version.
module purge
module load "${R_MODULE:-r}"

# Install packages once in the same R environment, not inside each job.
Rscript OregonVPD.R "$@"
