// I need to rename the assemblies and standardise their format to gzipped.

process RENAME_ASSEMBLIES {
    tag "$meta.id"
    label 'process_single'

    conda "${moduleDir}/environment.yml"
    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
        'https://depot.galaxyproject.org/singularity/coreutils:9.5' :
        'quay.io/biocontainers/coreutils:9.5' }"

    input:
    tuple val(meta), path(input_file), val(new_name)

    output:
    tuple val(meta), path("${new_name}.gz"), emit: renamed_assemblies, optional: true
    tuple val(meta), env('ASSEMBLY_STATUS'), emit: status
    tuple val("${task.process}"), val('bash'), eval("bash --version | head -1 | sed 's/.*version //; s/ .*//'"), topic: versions, emit: versions_rename_assemblies

    script:
    def is_gzipped = input_file.toString().endsWith('.gz')
    """
    # Count FASTA records to make sure assembly is not empty; gzip -cdf handles both gzipped and plain input.
    # grep -c reads the whole stream (no SIGPIPE under pipefail); '|| true' covers the 0-match exit code.
    n_seqs=\$(gzip -cdf ${input_file} | grep -c '^>' || true)

    if [ "\$n_seqs" -eq 0 ]; then
        ASSEMBLY_STATUS="empty"
        echo "WARNING: assembly '${input_file}' for sample '${meta.id}' is empty (0 sequences); skipping rename." >&2
    else
        ASSEMBLY_STATUS="ok"
        if [ "${is_gzipped}" == "true" ]; then
            # Already gzipped, just rename
            ln -srn ${input_file} ${new_name}.gz
        else
            # Gzip and rename
            gzip -c ${input_file} > ${new_name}.gz
        fi
    fi
    """
}
