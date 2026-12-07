include { FALCO as FALCO_RAW            } from '../../../modules/nf-core/falco/main'
include { FALCO as FALCO_AFTER_FASTP    } from '../../../modules/nf-core/falco/main'
include { FALCO as FALCO_AFTER_MERGE    } from '../../../modules/nf-core/falco/main'
include { FASTP as FASTP_TRIM           } from '../../../modules/nf-core/fastp/main'
include { FASTP as FASTP_MERGE          } from '../../../modules/nf-core/fastp/main'
include { FASTK_FASTK                   } from '../../../modules/nf-core/fastk/fastk/main'
include { FASTK_HISTEX                  } from '../../../modules/nf-core/fastk/histex/main'
include { GENESCOPEFK as GENESCOPEFK_P1 } from '../../../modules/nf-core/genescopefk/main'
include { GENESCOPEFK as GENESCOPEFK_P2 } from '../../../modules/nf-core/genescopefk/main'
include { FALCO_QCSTAT_COMPILING        } from '../../../modules/local/falco_qcstat_compiling/main'
include { FQSTAT                        } from '../../../modules/local/fqstat/main'
include { FQSTAT_SUMMARY                } from '../../../modules/local/fqstat_summary/main'
include { KMER_STAT_SUMMARY             } from '../../../modules/local/kmer_stat_summary/main'

// Check compressed file sizes without reading/decompressing FASTQ contents.
def passesTrimmedSize(meta, reads, minimumMb) {
    def readFiles = reads instanceof List ? reads : [reads]
    def totalBytes = readFiles.sum { it.size() } ?: 0L
    def minimumBytes = minimumMb * 1024L * 1024L
    if (totalBytes < minimumBytes) {
        log.warn "Skipping sample '${meta.id}' after fastp trimming: compressed FASTQ total ${totalBytes} bytes is below ${minimumMb} MB (${minimumBytes} bytes). No further per-sample analysis will be scheduled."
        return false
    }
    return true
}

workflow PREPROCESSING {

    take:

    ch_samplesheet // channel: [ val(meta), [ reads ] ]

    main:

    FALCO_RAW (
        ch_samplesheet
    )

    // FASTP expects [meta, reads, adapter_fasta].
    def fastp_adapter_fasta = params.fastp_adapter_fasta ? file(params.fastp_adapter_fasta, checkIfExists: true) : []

    // Step 1: quality trimming and filtering, keeping full trimmed R1/R2 output.
    ch_samplesheet_fastp_trim = ch_samplesheet.map { meta, reads -> [ meta, reads, fastp_adapter_fasta ] }

    FASTP_TRIM (
        ch_samplesheet_fastp_trim,
        false,
        false,
        false
    )

    // Filter once before every subsequent raw-read analysis and assembly branch.
    ch_trimmed_reads = FASTP_TRIM.out.reads.filter { meta, reads ->
        passesTrimmedSize(meta, reads, params.min_trimmed_size_mb)
    }

    // Step 2: merge from trimmed reads while retaining unmerged and merged outputs.
    ch_samplesheet_fastp_merge = ch_trimmed_reads.map { meta, reads -> [ meta, reads, [] ] }

    FASTP_MERGE (
        ch_samplesheet_fastp_merge,
        false,
        false,
        true
    )

    FALCO_AFTER_FASTP (
        ch_trimmed_reads
    )

    FALCO_AFTER_MERGE (
        FASTP_MERGE.out.reads_merged
    )

    ch_falco_qc_compiling_input = FALCO_RAW.out.txt
        .flatMap { meta, txt_files ->
            def files = txt_files instanceof List ? txt_files : [txt_files]
            files.collect { txt -> [ 'raw', txt ] }
        }
        .mix(
            FALCO_AFTER_FASTP.out.txt
                .flatMap { meta, txt_files ->
                    def files = txt_files instanceof List ? txt_files : [txt_files]
                    files.collect { txt -> [ 'trimmed', txt ] }
                }
        )
        .mix(
            FALCO_AFTER_MERGE.out.txt
                .flatMap { meta, txt_files ->
                    def files = txt_files instanceof List ? txt_files : [txt_files]
                    files.collect { txt -> [ 'merge', txt ] }
                }
        )
        .groupTuple(by: 0, sort: { a, b -> a.name <=> b.name })

    FALCO_QCSTAT_COMPILING (
        ch_falco_qc_compiling_input
    )

// make a mixed channel for trimmed R1/R2 and merged reads to be processed by FQSTAT.
    ch_fqstat_input = ch_trimmed_reads
        .mix( FASTP_MERGE.out.reads_merged )

    FQSTAT (
        ch_fqstat_input
    )

    ch_fqstat_summary_input = FQSTAT.out.stats
        .map { meta, stats_file -> stats_file }
        .flatten()
        .collect(sort: { a, b -> a.name <=> b.name })
        .filter { it }

    FQSTAT_SUMMARY (
        ch_fqstat_summary_input
    )

    FASTK_FASTK (
        ch_trimmed_reads
    )

    FASTK_HISTEX (
        FASTK_FASTK.out.hist
    )

    GENESCOPEFK_P1 (
        FASTK_HISTEX.out.hist
    )

    GENESCOPEFK_P2 (
        FASTK_HISTEX.out.hist
    )
// Prepare a mixed channel of FastK histograms and GeneScopeFK summaries for KMER_STAT_SUMMARY.

    ch_fastk_hist_input = FASTK_HISTEX.out.hist
        .map { meta, hist -> hist }
        .collect(sort: { a, b -> a.name <=> b.name })
        .filter { it }

    ch_fastk_log_input = FASTK_FASTK.out.log
        .map { meta, log -> log }
        .collect(sort: { a, b -> a.name <=> b.name })
        .filter { it }

    // Emit [] even if every model fails, so the K-mer summary can still run.
    ch_genescopefk_p1_summary_input = GENESCOPEFK_P1.out.summary
        .map { meta, summary -> summary }
        .toList()
        .map { files -> files.sort { a, b -> a.name <=> b.name } }

    ch_genescopefk_p2_summary_input = GENESCOPEFK_P2.out.summary
        .map { meta, summary -> summary }
        .toList()
        .map { files -> files.sort { a, b -> a.name <=> b.name } }

    ch_genescopefk_p1_log_input = GENESCOPEFK_P1.out.log
        .map { meta, log -> log }
        .toList()
        .map { files -> files.sort { a, b -> a.name <=> b.name } }

    ch_genescopefk_p2_log_input = GENESCOPEFK_P2.out.log
        .map { meta, log -> log }
        .toList()
        .map { files -> files.sort { a, b -> a.name <=> b.name } }

    KMER_STAT_SUMMARY (
        ch_fastk_hist_input,
        ch_fastk_log_input,
        ch_genescopefk_p1_summary_input,
        ch_genescopefk_p2_summary_input,
        ch_genescopefk_p1_log_input,
        ch_genescopefk_p2_log_input
    )

    emit:
    fastp_reads            = ch_trimmed_reads  // complete trimmed R1 && R2 for passing samples
    fastp_reads_merged     = FASTP_MERGE.out.reads_merged
    fastp_reads_unmerged   = FASTP_MERGE.out.reads         // unmerged after merge attempt
    falco_raw_html         = FALCO_RAW.out.html
    falco_after_fastp_html = FALCO_AFTER_FASTP.out.html
    falco_after_merge_html = FALCO_AFTER_MERGE.out.html
    falco_qc_stats         = FALCO_QCSTAT_COMPILING.out.stats
    fq_stats               = FQSTAT.out.stats
    fq_stats_summary       = FQSTAT_SUMMARY.out.summary
    fastk_ktab             = FASTK_FASTK.out.ktab
    fastk_hist             = FASTK_FASTK.out.hist
    histex_txt             = FASTK_HISTEX.out.hist
    genescopefk_summary    = GENESCOPEFK_P1.out.summary.mix( GENESCOPEFK_P2.out.summary )
    kmer_stats_summary     = KMER_STAT_SUMMARY.out.summary
}
