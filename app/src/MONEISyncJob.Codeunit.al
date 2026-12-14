namespace MONEI.Payments;

using System.Threading;

/// <summary>
/// The job queue entry that checks MONEI for the open payment links, and the Check now and Schedule sync actions.
/// Runs with no user: it shows no dialog, and one row that fails never stops the other rows.
/// </summary>
codeunit 70500007 "MONEI Sync Job"
{
    Access = Internal;
    TableNo = "Job Queue Entry";

    var
        TelemetryCategoryTok: Label 'MONEI', Locked = true;
        SyncFailedTelemetryTxt: Label 'The MONEI sync of one payment row failed: %1', Locked = true, Comment = '%1 = the error code';

    trigger OnRun()
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        if not FilterOpenRows(MONEIPayment) then
            exit;
        MONEIPayment.SetFilter("Next Check At", '<=%1', CurrentDateTime());
        SyncRows(MONEIPayment);
    end;

    /// <summary>
    /// Checks every open row of the current mode at once, whatever its Next Check At.
    /// </summary>
    procedure CheckNow()
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        if not FilterOpenRows(MONEIPayment) then
            exit;
        SyncRows(MONEIPayment);
    end;

    /// <summary>
    /// Creates the recurring job queue entry that runs this codeunit every 5 minutes, or sets a stopped one to Ready again.
    /// </summary>
    procedure ScheduleSync()
    var
        JobQueueEntry: Record "Job Queue Entry";
        EmptyRecordId: RecordId;
    begin
        JobQueueEntry.SetRange("Object Type to Run", JobQueueEntry."Object Type to Run"::Codeunit);
        JobQueueEntry.SetRange("Object ID to Run", Codeunit::"MONEI Sync Job");
        if JobQueueEntry.FindFirst() then begin
            // An entry that stopped on an error or was put on hold must poll again.
            if JobQueueEntry.Status in [JobQueueEntry.Status::Error, JobQueueEntry.Status::"On Hold"] then
                JobQueueEntry.Restart();
            exit;
        end;
        // Starting Time 0T: the default 08:00 start would leave a gap each night.
        JobQueueEntry.ScheduleRecurrentJobQueueEntryWithFrequency(
            JobQueueEntry."Object Type to Run"::Codeunit, Codeunit::"MONEI Sync Job", EmptyRecordId, 5, 0T);
    end;

    // Only the rows of the current key's mode: a temporary key switch must not touch the other mode's rows.
    // Gated on the key, not on Enabled: links already sent stay payable after MONEI is turned off.
    local procedure FilterOpenRows(var MONEIPayment: Record "MONEI Payment"): Boolean
    var
        MONEISetup: Record "MONEI Setup";
    begin
        if not MONEISetup.Get() then
            exit(false);
        if not MONEISetup.HasAPIKey() then
            exit(false);
        MONEIPayment.SetCurrentKey("Next Check At");
        MONEIPayment.SetOpenFilter();
        MONEIPayment.SetRange("Needs Review", false);
        MONEIPayment.SetRange("Live Mode", MONEISetup."Key Live Mode");
        exit(true);
    end;

    // The row numbers are read first: Sync commits and moves Next Check At, so a record set read during the loop could skip or repeat rows.
    local procedure SyncRows(var MONEIPayment: Record "MONEI Payment")
    var
        EntryNos: List of [Integer];
        EntryNo: Integer;
    begin
        if MONEIPayment.FindSet() then
            repeat
                EntryNos.Add(MONEIPayment."Entry No.");
            until MONEIPayment.Next() = 0;

        // Codeunit.Run catches any error of one row, for example a row lock that times out, so the loop goes on.
        foreach EntryNo in EntryNos do
            if MONEIPayment.Get(EntryNo) then begin
                ClearLastError();
                if not Codeunit.Run(Codeunit::"MONEI Payments", MONEIPayment) then
                    Session.LogMessage('0000MOS', StrSubstNo(SyncFailedTelemetryTxt, GetLastErrorCode()), Verbosity::Warning,
                        DataClassification::SystemMetadata, TelemetryScope::ExtensionPublisher, 'Category', TelemetryCategoryTok);
            end;
    end;
}
