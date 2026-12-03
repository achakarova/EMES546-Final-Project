#!/bin/bash
#SBATCH --job-name=oregon-analysis
#SBATCH --output=oregon-analysis-%j.out
#SBATCH --time=01:00:00
#SBATCH --mem=8G
#SBATCH --cpus-per-task=1
set -eo pipefail
cd /nas/longleaf/home/achakaro/OregonProj/
module load r/4.5.0
export R_LIBS_USER="$PWD/.R-library/x86_64-pc-linux-gnu/4.5.0"
Rscript "${1:?Pass an R script filename after OregonAnalysis.bash}"
