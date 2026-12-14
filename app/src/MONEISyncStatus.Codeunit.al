namespace MONEI.Payments;

/// <summary>
/// Phase 1 of Sync: reads the payment status at MONEI, cancels a link that the invoice no longer matches, and stores the status.
/// Its errors are transient: Sync writes them to Last Error and the row is checked again later.
/// </summary>
codeunit 70500005 "MONEI Sync Status"
{
    Access = Internal;
    TableNo = "MONEI Payment";

    var
        PaymentFailedMsg: Label 'The payment failed. Send the invoice again: the customer gets a new link.';
        StatusReviewMsg: Label 'The payment status at MONEI is %1. Check the payment in the MONEI Dashboard.', Comment = '%1 = the payment status';

    trigger OnRun()
    var
        MONEIPayments: Codeunit "MONEI Payments";
        Response: JsonObject;
        MONEIStatus: Enum "MONEI Payment Status";
    begin
        MONEIStatus := MONEIPayments.FetchPayment(Rec."Payment Id", Response);
        if MONEIStatus = MONEIStatus::Pending then
            if not MONEIPayments.IsLinkCurrent(Rec) then
                if MONEIPayments.CancelPayment(Rec."Payment Id") then
                    MONEIStatus := MONEIStatus::Canceled
                else
                    // A refused cancel does not mean the buyer is paying: act on the status the payment has now.
                    MONEIStatus := MONEIPayments.FetchPayment(Rec."Payment Id", Response);

        // Locked after the requests, so no lock is held while MONEI answers. The row is read again because
        // another sync may have closed it or posted its receipt meanwhile; a closed row never opens again.
        Rec.ReadIsolation := IsolationLevel::UpdLock;
        Rec.Get(Rec."Entry No.");
        if not Rec.IsOpen() or Rec."Needs Review" then
            exit;

        SetStatus(Rec, MONEIStatus);
        Rec."Last Error" := '';
        Rec.Modify();
    end;

    local procedure SetStatus(var MONEIPayment: Record "MONEI Payment"; MONEIStatus: Enum "MONEI Payment Status")
    begin
        case MONEIStatus of
            MONEIStatus::"Not Found":
                MONEIPayment.SetNotFound();
            MONEIStatus::Failed:
                begin
                    MONEIPayment.Status := MONEIStatus;
                    MONEIPayment.SetReview(PaymentFailedMsg);
                end;
            MONEIStatus::Authorized, MONEIStatus::Refunded, MONEIStatus::"Partially Refunded", MONEIStatus::Unknown:
                begin
                    MONEIPayment.Status := MONEIStatus;
                    MONEIPayment.SetReview(StrSubstNo(StatusReviewMsg, MONEIStatus));
                end;
            else
                MONEIPayment.Status := MONEIStatus;
        end;
    end;
}
