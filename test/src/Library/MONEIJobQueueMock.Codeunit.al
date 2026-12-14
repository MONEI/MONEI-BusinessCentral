namespace MONEI.Payments.Tests;

using System.Threading;

/// <summary>
/// Stops job queue entries from creating real scheduled tasks in the test container, and marks them as scheduled.
/// Bind it with BindSubscription.
/// </summary>
codeunit 70500951 "MONEI Job Queue Mock"
{
    EventSubscriberInstance = Manual;

    [EventSubscriber(ObjectType::Table, Database::"Job Queue Entry", 'OnBeforeScheduleTask', '', false, false)]
    local procedure HandleScheduleTask(var JobQueueEntry: Record "Job Queue Entry"; var TaskGUID: Guid; var IsHandled: Boolean)
    begin
        TaskGUID := CreateGuid();
        IsHandled := true;
    end;
}
