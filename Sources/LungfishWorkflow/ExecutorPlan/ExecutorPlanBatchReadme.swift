// ExecutorPlanBatchReadme.swift - README.txt of a batch: how to run it on either launcher and bring it home (C5 lane LAUNCH)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The text of a batch's `README.txt`, the lab's commands for both launchers: `run.dag` on an HTCondor pool and
/// `run-local.sh` on one Linux machine, the steps for a held job in UX's words (C5 D14), and the one copy step and the
/// whole-batch adopt in the BADOPT ruling's order. It names no site (O41) but one transfer host, flagged untested (O57).
/// Every path and number in it is the batch's own (C5 D13), the staging folder, the batch's name, the image and the most
/// jobs at once, except the measured examples of R3 and R4, which the text says are examples.
package enum ExecutorPlanBatchReadme {
    package static let fileName = "README.txt"

    /// `stagedReads` says that reads of the batch are in the staging folder already (C6 ruling STAGED), which changes
    /// two passages, `listed` and `dataFolders`, and adds R1, R2 and R3 of rows P3-R1 to P3-R9 and the sentence of R8 on
    /// removing the staged reads (Phase 3.3 lane P3WORDS). Both READMEs share R4 to R9, since the way home and the local
    /// route are the same for both (ruling ARCH-P3WORDS). The figures 34.6 GB (R3) and 4.96 GB in 1 min 54 s (R4) are
    /// measured examples of one batch, and the text says so.
    package static func text(layout: ExecutorPlanStagingLayout, image: ExecutorPlanImageFile, maxJobs: Int,
                             stagedReads: Bool) -> String {
        let batch = layout.batch
        let staging = layout.folder
        let listed = stagedReads
            ? "staging-files.json lists the files the jobs read, each with its size and its SHA-256. Each file\n"
                + "other than the image and the reads also has a source, the file on the Mac to copy or link. The\n"
                + "image and the reads are in the staging folder already, and each job checks each read against its\n"
                + "size and SHA-256 before any step runs."
            : "staging-files.json lists the files the jobs read, each with its size and its SHA-256. Each file\n"
                + "other than the image also has a source, the file on the Mac to copy or link. The image is staged\n"
                + "already."
        let localData = [
            "   On a machine that reaches the staging folder, \(staging) can be the data folder.",
            "   Then this step copies nothing. A file in shared/ that has another size than the one listed is not the",
            "   listed file, so copy it again.",
        ].joined(separator: "\n")
        let localReads = [
            "   A local run takes the reads of a staged batch from the staging folder, since they have no source on",
            "   the Mac to copy from. In one measured example the reads of a batch were 34.6 GB, and your batch has",
            "   its own size, the total of the sizes that staging-files.json lists for its reads.",
        ].joined(separator: "\n")
        let dataFolders = stagedReads
            ? "   the folders that hold the reads, and images/ for Apptainer. A Docker run reads no images/ folder.\n"
                + localData + "\n\n" + localReads
            : "   batches/\(batch)/, and images/ for Apptainer. A Docker run reads no images/ folder.\n" + localData
        let returned = "\(layout.batchFolder)/<sample>/\(HTCondorSubmitTemplate.resultFolderName)/"
        let script = LinuxRunScript.fileName
        let jobs = LinuxRunScript.jobsFileName
        let logs = HTCondorSubmitTemplate.logsFolderName
        let result = HTCondorSubmitTemplate.resultFolderName
        let record = HTCondorSubmitTemplate.runRecordName
        let dag = HTCondorDAG.fileName
        // The nine points of rows P3-R1 to P3-R9 (Phase 3.3 lane P3WORDS). R4 to R9 are in both READMEs, since the way home
        // and the local route are the same for both (ruling ARCH-P3WORDS). R1, R2, R3 and the sentence of R8 on removing
        // the staged reads depend on reads that have no source on the Mac, so only the README of a staged batch has them.
        func passage(_ lines: [String]) -> String { "\n\n" + lines.joined(separator: "\n") }
        func staged(_ lines: [String]) -> String { stagedReads ? passage(lines) : "" }
        let checkReads = staged([
            "   Before you submit, check that each read of the batch is at its stagingPath with the size that",
            "   staging-files.json lists. Leave the reads there until every job has run. A read missing from the",
            "   staging folder holds its job, and that job leaves no run record.",
        ])
        let sheetPaths = staged([
            "With --staged-reads, r1 and r2 are absolute paths of files in the staging folder, and not paths on the Mac.",
            "Each of those files has a row in the list that --staged-reads reads, with the columns file, bytes and sha256.",
        ])
        let copyHome = passage([
            "   A host that needs ssh -F <config file> or other ssh options needs them in rsync too. Run",
            "   export RSYNC_RSH='ssh -F <config file>' on its own line before the command, or change rsync -a",
            "   in the command to rsync -e 'ssh -F <config file>' -a. The copy brings the payloads of every sample",
            "   home. As a measured example, the payloads of one batch were 4.96 GB and took 1 min 54 s to copy, and",
            "   your batch has its own size and time. For a larger batch, copy through a transfer host. At CHTC that",
            "   is transfer.chtc.wisc.edu, which needs a NetID and Duo. That host is untested.",
        ])
        let adoptNotes = passage([
            "   When no project is at <project>, the adopt makes one there. The adopt copies each payload into its",
            "   bundle and leaves the returned copy where it is, so the Mac needs the space for the payloads twice,",
            "   unless the batch folder and the project are on one APFS volume, where the second copy shares the",
            "   space of the first. After the adopt the folder <sample>/out/ may be deleted.",
        ])
        let removeReads = stagedReads
            ? "\n   The staged reads may be removed too, once every job has run and you will not run the batch again."
            : ""
        let cleanUp = passage([
            "6. Clean up the staging folder last. When the adopt has finished and no sample was refused, the folders",
            "   \(returned) in the staging folder may be removed.",
        ]) + removeReads
        let adoptStep3 = [
            "3. Do not copy \(logs)/, since the adopt reads no log. Do not copy a plan.json back from the Linux",
            "   side, since the adopt must read the one the Mac wrote. A run of \(script) leaves <sample>/\(logs)/ beside",
            "   <sample>/\(result)/, so copy the files inside \(result)/ and not the whole sample folder. An HTCondor",
            "   \(result)/ holds no \(logs)/, so there is nothing to leave out of it.",
        ].joined(separator: "\n")
        return """
        \(fileName) - how to run the batch \(batch) and bring its results back to the Mac. Written by Lungfish.

        This folder holds one plan for each sample, in a folder named by the sample. It has two ways to run
        them. Use \(dag) on an HTCondor pool. Use \(script) on one machine with Apptainer or Docker, which
        can be a Linux machine or a Mac with Docker. \(jobs) lists the samples, one row each.
        \(listed)


        Run on an HTCondor pool

        1. For each file in staging-files.json that has a source, copy or link that source to the file's
           stagingPath, below \(staging). A source that does not start with / is inside this folder. The name
           of a file in shared/ starts with its SHA-256, so a file already there with the listed size is the
           same file. Leave it, and never copy over it, since the jobs of other batches may be reading it.\(checkReads)

        2. Copy this folder to the machine you submit from, and run this from inside it:

           condor_submit_dag \(dag)

           Each sample's job returns its files to \(returned)
           and its step logs to <sample>/\(logs)/ in this folder.

        \(dag) runs at most \(maxJobs) jobs at once, from its line MAXJOBS lge \(maxJobs). To change that, edit the
        number on that line before you submit.

        The jobs ask for machines that reach the staging folder, run EL9 or later and are x86-64. On another
        pool, write the batch again with --job-requirements '<expression>', which replaces that whole
        requirements line of sample.sub.

        The sample sheet of a batch is a comma-separated file, samples.csv, with a header line and one line for
        each sample. Lungfish reads it on the Mac, when it writes the batch with --samplesheet samples.csv.
        The columns sample, r1 and r2 name the sample and its two read files, and a relative path is read
        from the folder that holds the sheet. The optional column request_disk gives that sample's disk
        request in whole GB in place of the size Lungfish works out, and an empty cell keeps that size:

           sample,r1,r2,request_disk
           S1,S1_R1.fastq.gz,S1_R2.fastq.gz,40
           S2,S2_R1.fastq.gz,S2_R2.fastq.gz,\(sheetPaths)


        If a sample's job is held

        A held job stops and waits, and the batch does not finish until you deal with it.

        1. See which sample is held, and why:

           condor_q -hold -af ClusterId ProcId DAGNodeName ExitCode HoldReasonCode NumHolds HoldReason

           Each line gives the job's two numbers, the sample's name, the run's exit code, the hold's
           code, how many times the job has been held and the reason HTCondor gave.
           To see every sample's state, read \(dag).status. In \(logs)/<sample>.log a hold
           shows as "Job was evicted" and then "Job was held". Both lines are one hold, not a move to
           another machine.

        2. If the hold's code is 12 and the exit code is 0, the run finished and only sending its files
           back failed. If the code is 13, the job could not fetch one of its input files, so it never
           ran and its exit code reads undefined. HTCondor releases a job held for either reason by
           itself, at most twice, so leave it. A job held a third time stays held. If its reason says the
           transfer made no progress, release the job yourself once the staging folder answers:

           condor_release <ClusterId>.<ProcId>

           For any other hold, fix what the reason names. If it says an output file could not be sent
           back, that sample's job returned no reads. Read its run record, \(returned)\(record), and its
           log, <sample>/\(logs)/ in this folder, to see which step stopped. A job the executor refuses
           before its first step leaves only the record. A job that lge-job.sh refuses leaves no record,
           so read \(logs)/<sample>.err.

        3. Running the sample again replaces its run record, so copy it aside if it is there. Then remove
           the held job. HTCondor counts that sample as failed and goes on with the others:

           cp \(returned)\(record) <sample>/run-record-<ClusterId>.json
           condor_rm <ClusterId>.<ProcId>

        4. When the other samples have finished, the run stops and writes \(dag).rescue001, which lists
           the samples still to run. Run the batch again from this folder:

           condor_submit_dag \(dag)

           HTCondor reads the rescue file and runs only those samples.

        5. When every sample has finished, copy the results back to the Mac and adopt the batch, as
           "Bring the results back to the Mac" says below.


        Run on one machine with Apptainer or Docker

        1. Copy this folder to the machine that runs it, a Linux machine or a Mac with Docker.

        2. Make a data folder there and copy or link into it each file staging-files.json lists, at its
           stagingPath with \(staging)/ taken off the front. That gives the folders shared/ and
        \(dataFolders)

        3. Run one of these from inside this folder:

           sh \(script) --runtime apptainer --data <data folder>
           sh \(script) --runtime docker --image <image> --data <data folder>

           Apptainer runs images/\(image.fileName) of the data folder, once its SHA-256 matches the plans.
           Docker runs <image>, a Docker image for linux/amd64 made from that same file. The lab's
           launcher-tier.sh image command makes one.

        \(script) runs at most \(maxJobs) samples at once, the same number as \(dag). --jobs <n> changes it.
        --sample <name> runs one sample. Each sample works in its own folder under scratch/ in this folder,
        or under --scratch <folder>, which needs the free space of the sample's request_disk in \(dag).

        Each sample leaves <sample>/\(result)/ with its run record, its reports and its reads, and
        <sample>/\(logs)/ with its step logs. \(logs)/<sample>.out and \(logs)/<sample>.err hold the run's output.
        Those are the logs of the job. \(script) prints its progress to its own output, a line when a
        sample starts and a line when it finishes. It prints none of the job's output.
        \(script) skips a sample that has a \(result)/ folder, so running it again runs only the samples
        that returned nothing. Delete a sample's \(result)/ folder to run that sample again.


        Bring the results back to the Mac

        1. The adopt reads one folder for each sample: the plan.json your Mac wrote, with the job's
           files beside it.

        2. For every sample, copy the files inside \(result)/ into that sample's folder on the Mac, next to
           plan.json. It is one step for both launchers, and only the source differs. After an HTCondor
           run the source is \(returned) on the machine that holds the staging folder. After a run of
           \(script) it is <sample>/\(result)/ in this folder on the machine that ran it. The slash after
           \(result) matters. Run this on the Mac, from the folder that holds \(batch):

           for sample in $(grep -v '^#' \(batch)/\(jobs) | cut -f 1); do rsync -a <source>/"$sample"/\(result)/ \(batch)/"$sample"/; done

           <source> is <host>:\(layout.batchFolder) after an HTCondor run, or <host>:<this folder on the
           machine that ran \(script)> after a run of \(script). When the files are on this Mac, <source>
           is that folder alone, with no <host>:. The rsync command reaches <host> through your ssh setup,
           so a name from your ssh config works.\(copyHome)

        \(adoptStep3)

        4. Adopt the whole folder:

           lungfish-cli import fastq \(batch) --adopt --project <project>\(adoptNotes)

           A batch is adopted whole: when any sample is refused, nothing is imported and each refused
           sample is listed by name. Fix or rerun it, then adopt the whole batch again. The project must
           not already hold a bundle with the name of a sample of the batch, and the adopt refuses that
           sample if it does. To start over, delete those bundles from the project and adopt the batch
           again. These are four of the lines you may meet:

           <sample>: its job returned nothing. The folder holds no \(record).
             (a held or removed job, or a copy not made)
           <sample>: its job returned no reads. The payload <path> is missing from the folder.
           <sample>: The job's files are in the folder \(result). Copy everything inside \(result) into the folder <sample>, next to plan.json.
           <sample>: The project already holds the bundle <bundle>.

        5. When the adopt stops after some samples (a full disk, a cancel), the bundles it made stay
           whole and are named in the message: delete them from the project and adopt the batch again.
           The message says: To adopt the rest, delete the imported bundles and adopt the batch again.\(cleanUp)

        """
    }

    /// The `README.txt` of a batch of schema 2 plans (lane EX-SUBMIT): the same two launchers and held-job steps, the
    /// words of ``ExecutorPlanFolderWriter/placements(of:shared:)`` for each barcode list the person supplied, the files
    /// that come home and the `staged` outputs that stay in the staging folder. No read import adopts such a batch.
    /// `indexFiles` says that the jobs read index files where an earlier run left them, which have no source on the Mac, so
    /// the sentence on sources names them too (STAR-PLAN-README-INDEX-OPENING). `stagedReads` says that the reads are in the
    /// staging folder already and have no source either, so the sentence names them and says where they are
    /// (EXECUTOR-README-STAGED-READS-WORDS).
    package static func schemaTwoText(layout: ExecutorPlanStagingLayout, image: ExecutorPlanImageFile, maxJobs: Int,
                                      home: [String], staged: [String], placements: [String], indexFiles: Bool = false,
                                      stagedReads: Bool = false) -> String {
        let (apart, andIndex) = indexFiles ? (",", " and an index file an earlier run left") : (" and", "")
        let (reads, inStaging) = stagedReads ? (", the reads", "\nThe reads are in the staging folder already.") : ("", "")
        let batch = layout.batch
        let staging = layout.folder
        let returned = "\(layout.batchFolder)/<sample>/\(HTCondorSubmitTemplate.resultFolderName)/"
        let kept = "\(layout.batchFolder)/<sample>/\(HTCondorSubmitTemplate.stagedFolderName)/"
        let script = LinuxRunScript.fileName
        let logs = HTCondorSubmitTemplate.logsFolderName
        let result = HTCondorSubmitTemplate.resultFolderName
        let record = HTCondorSubmitTemplate.runRecordName
        let dag = HTCondorDAG.fileName
        let list = { (paths: [String]) in paths.isEmpty ? "   (none)" : paths.map { "   \($0)" }.joined(separator: "\n") }
        let supplied = placements.isEmpty ? "" : "\n\nBarcode lists you supplied\n\n"
            + placements.map { "\($0) A run of \(script) takes the list from shared/ of its data folder under the same name." }
                .joined(separator: "\n\n")
        return """
        \(fileName) - how to run the batch \(batch) and bring its results back to the Mac. Written by Lungfish.

        This folder holds one plan for each job, in a folder named by the job. Each plan runs a chain of pinned
        tools in the image \(image.fileName). Use \(dag) on an HTCondor pool, or \(script) on one machine with
        Apptainer or Docker. \(LinuxRunScript.jobsFileName) lists the jobs, one row each. staging-files.json lists
        the files the jobs read, each with its size and its SHA-256. Each file other than the image\(reads)\(apart) a barcode
        list you supplied\(andIndex) also has a source, the file on the Mac to copy or link.\(inStaging)\(supplied)


        What a job returns

        Each job returns its run record and each file that comes home to \(returned)
        at its plan path, and its step logs to <sample>/\(logs)/ in this folder. The files that come home:

        \(list(home))

        Each staged output stays in the staging folder at \(kept)<path>, where the job
        puts it. Leave it there and do not rename it. A later plan pins it by the SHA-256 and size that the run
        record states, and its job checks them before any tool starts. The staged outputs:

        \(list(staged))

        Each job asks for the memory, CPUs and disk that its VARS line in \(dag) gives.


        Run on an HTCondor pool

        1. For each file in staging-files.json that has a source, copy or link that source to the file's
           stagingPath, below \(staging). A source that does not start with / is inside this folder. The name
           of a file in shared/ starts with its SHA-256, so a file already there with the listed size is the
           same file. Leave it, and never copy over it, since the jobs of other batches may be reading it.

        2. Copy this folder to the machine you submit from, and run this from inside it:

           condor_submit_dag \(dag)

        \(dag) runs at most \(maxJobs) jobs at once, from its line MAXJOBS lge \(maxJobs). The jobs ask for machines that
        reach the staging folder, run EL9 or later and are x86-64.

        If a job is held, see which one and why:

           condor_q -hold -af ClusterId ProcId DAGNodeName ExitCode HoldReasonCode NumHolds HoldReason

        If the code is 12 and the exit code is 0, only sending its files back failed. If the code is 13, the job
        could not fetch an input file and never ran. HTCondor releases a job held for either reason by itself,
        at most twice. If a job is held a third time and its reason says the transfer made no progress, run
        condor_release <ClusterId>.<ProcId> once the staging folder answers. For any other hold, read the job's
        run record, \(returned)\(record), and its log in <sample>/\(logs)/
        to see which step stopped. A job that lge-job.sh refuses leaves no record, so read \(logs)/<sample>.err.
        Then run condor_rm <ClusterId>.<ProcId>, and when the other jobs have finished run condor_submit_dag
        \(dag) again from this folder to run the rest.
        \(schemaTwoLocal(staging: staging, script: script, maxJobs: maxJobs, result: result, logs: logs, batch: batch))
        """
    }

    /// The local run and the way home of ``schemaTwoText(layout:image:maxJobs:home:staged:placements:indexFiles:stagedReads:)``.
    private static func schemaTwoLocal(staging: String, script: String, maxJobs: Int, result: String, logs: String,
                                       batch: String) -> String {
        let staged = HTCondorSubmitTemplate.stagedFolderName
        return """


        Run on one machine with Apptainer or Docker

        1. Copy this folder to the machine that runs it, a Linux machine or a Mac with Docker.

        2. Make a data folder there and copy or link into it each file staging-files.json lists, at its
           stagingPath with \(staging)/ taken off the front, a barcode list you supplied too. That gives
           the folders shared/ and batches/\(batch)/, and images/ for Apptainer. A Docker run reads no images/
           folder.

        3. Run one of these from inside this folder:

           sh \(script) --runtime apptainer --data <data folder>
           sh \(script) --runtime docker --image <image> --data <data folder>

        \(script) runs at most \(maxJobs) jobs at once. Each job leaves <sample>/\(result)/ with its run record and
        each file that comes home, <sample>/\(staged)/ with each staged output at its plan path, and
        <sample>/\(logs)/ with its step logs. \(script) skips a job that has a \(result)/ folder. Delete that
        folder to run the job again.


        Bring the results back to the Mac

        For every job, copy the files inside \(result)/ into that job's folder on the Mac, next to plan.json.
        Do not copy \(logs)/ or a plan.json from the Linux side. The staged outputs stay on the Linux side.

        """
    }
}
