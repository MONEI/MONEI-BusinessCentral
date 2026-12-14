namespace MONEI.Payments;

using Microsoft.Finance.GeneralLedger.Journal;
using Microsoft.Finance.GeneralLedger.Posting;
using Microsoft.Foundation.NoSeries;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using System.Environment;

/// <summary>
/// Phase 2 of Sync: posts the customer payment for a paid link, applied to the invoice while the invoice is open.
/// Sync reads the payment at MONEI first and passes it with SetPayment. Errors here stop the row: Sync flags it for review with the error in Last Error.
/// </summary>
codeunit 70500006 "MNI Post Receipt"
{
    Access = Internal;
    TableNo = "MNI Payment";

    var
        PaymentResponse: JsonObject;
        PaymentStatus: Enum "MNI Payment Status";
        EURTok: Label 'EUR', Locked = true;
        DescriptionTok: Label 'MONEI %1', Locked = true, Comment = '%1 = the MONEI payment ID';
        StatusChangedMsg: Label 'The payment status at MONEI changed to %1 before the receipt was posted. Nothing was posted. Check the payment in the MONEI Dashboard.', Comment = '%1 = the payment status';
        OrderIdMismatchMsg: Label 'MONEI returned the order ID %1, but this link has the order ID %2. Nothing was posted.', Comment = '%1 = the order ID from MONEI, %2 = the order ID of the link';
        CurrencyMismatchMsg: Label 'MONEI returned the currency %1, but this link is in EUR. Nothing was posted.', Comment = '%1 = the currency code from MONEI';
        AmountMismatchMsg: Label 'MONEI returned the amount %1, but this link is for %2. Nothing was posted.', Comment = '%1 = the amount from MONEI, %2 = the amount of the link';
        IncompleteAnswerMsg: Label 'The answer from MONEI was not complete. Nothing was posted.';
        NotAppliedMsg: Label 'The payment is posted, but it is not fully applied to the invoice. Apply the rest of the payment yourself.';
        TestPaymentMsg: Label 'This is a test-mode payment, and this is a production environment. Business Central posts test-mode payments only in a sandbox environment. Nothing was posted.';

    trigger OnRun()
    var
        EnvironmentInformation: Codeunit "Environment Information";
        ReviewReason: Text;
    begin
        // The lock is held until the receipt is committed, so a second sync of the same row waits and then sees Receipt Posted.
        Rec.ReadIsolation := IsolationLevel::UpdLock;
        Rec.Get(Rec."Entry No.");
        if Rec."Receipt Posted" or Rec."Needs Review" then
            exit;
        if not (Rec.Status in [Rec.Status::Succeeded, Rec.Status::"Paid Out"]) then
            exit;

        ReviewReason := GetMismatch(Rec);
        // A test payment must not close a real invoice with money that never arrived. Only an online production
        // environment is checked: a container (CI, e2e, local development) is neither SaaS nor a real company.
        if (ReviewReason = '') and not Rec."Live Mode" then
            if EnvironmentInformation.IsSaaS() and EnvironmentInformation.IsProduction() then
                ReviewReason := TestPaymentMsg;
        Rec.Status := PaymentStatus;
        if ReviewReason <> '' then begin
            Rec.SetReview(ReviewReason);
            Rec.Modify();
            exit;
        end;

        PostPayment(Rec);
        Rec.Modify();
    end;

    /// <summary>
    /// Sets the payment as MONEI returned it in the read just before the run.
    /// </summary>
    procedure SetPayment(NewStatus: Enum "MNI Payment Status"; NewResponse: JsonObject)
    begin
        PaymentStatus := NewStatus;
        PaymentResponse := NewResponse;
    end;

    local procedure GetMismatch(MNIPayment: Record "MNI Payment"): Text
    var
        MNIPayments: Codeunit "MNI Payments";
        OrderId: Text;
        Currency: Text;
        AmountText: Text;
        Amount: Integer;
    begin
        if not (PaymentStatus in [PaymentStatus::Succeeded, PaymentStatus::"Paid Out"]) then
            exit(StrSubstNo(StatusChangedMsg, PaymentStatus));
        if not MNIPayments.GetJsonText(PaymentResponse, '$.orderId', OrderId) then
            exit(IncompleteAnswerMsg);
        if not MNIPayments.GetJsonText(PaymentResponse, '$.currency', Currency) then
            exit(IncompleteAnswerMsg);
        if not MNIPayments.GetJsonText(PaymentResponse, '$.amount', AmountText) then
            exit(IncompleteAnswerMsg);
        if not Evaluate(Amount, AmountText, 9) then
            exit(IncompleteAnswerMsg);

        if OrderId <> MNIPayment."Order Id" then
            exit(StrSubstNo(OrderIdMismatchMsg, OrderId, MNIPayment."Order Id"));
        if Currency <> EURTok then
            exit(StrSubstNo(CurrencyMismatchMsg, Currency));
        if Amount <> MNIPayments.ToMinorUnits(MNIPayment.Amount) then
            exit(StrSubstNo(AmountMismatchMsg, Format(Amount / 100, 0, '<Precision,2:2><Standard Format,0>'), Format(MNIPayment.Amount, 0, '<Precision,2:2><Standard Format,0>')));
        exit('');
    end;

    local procedure PostPayment(var MNIPayment: Record "MNI Payment")
    var
        MNISetup: Record "MNI Setup";
        SalesInvoiceHeader: Record "Sales Invoice Header";
        InvoiceEntry: Record "Cust. Ledger Entry";
        TempGenJournalLine: Record "Gen. Journal Line" temporary;
        MNIPayments: Codeunit "MNI Payments";
        NoSeries: Codeunit "No. Series";
        GenJnlPostLine: Codeunit "Gen. Jnl.-Post Line";
        DocumentNo: Code[20];
    begin
        MNISetup.Get();
        MNISetup.TestField("Payment Nos.");
        MNISetup.TestField("Clearing Account No.");
        SalesInvoiceHeader.Get(MNIPayment."Invoice No.");
        DocumentNo := NoSeries.GetNextNo(MNISetup."Payment Nos.", Today());

        TempGenJournalLine.Init();
        TempGenJournalLine."Posting Date" := Today();
        TempGenJournalLine."Document Date" := Today();
        TempGenJournalLine."Document Type" := TempGenJournalLine."Document Type"::Payment;
        TempGenJournalLine."Document No." := DocumentNo;
        TempGenJournalLine."Account Type" := TempGenJournalLine."Account Type"::Customer;
        TempGenJournalLine.Validate("Account No.", MNIPayment."Customer No.");
        TempGenJournalLine.Validate("Currency Code", SalesInvoiceHeader."Currency Code");
        if MNISetup."Clearing Account Type" = MNISetup."Clearing Account Type"::"G/L Account" then
            TempGenJournalLine."Bal. Account Type" := TempGenJournalLine."Bal. Account Type"::"G/L Account"
        else
            TempGenJournalLine."Bal. Account Type" := TempGenJournalLine."Bal. Account Type"::"Bank Account";
        TempGenJournalLine.Validate("Bal. Account No.", MNISetup."Clearing Account No.");
        TempGenJournalLine.Validate(Amount, -MNIPayment.Amount);
        // External Document No. holds only 35 of the 40 characters, so the Description keeps the full payment ID.
        TempGenJournalLine."External Document No." := CopyStr(MNIPayment."Payment Id", 1, MaxStrLen(TempGenJournalLine."External Document No."));
        TempGenJournalLine.Description := StrSubstNo(DescriptionTok, MNIPayment."Payment Id");
        // Set without Validate: its payment tolerance check can ask the user, and Sync runs with no user.
        // A closed invoice (paid another way meanwhile) gets the payment unapplied, and the row is flagged below.
        if MNIPayments.FindPayableInvoiceEntry(SalesInvoiceHeader, InvoiceEntry) then begin
            TempGenJournalLine."Applies-to Doc. Type" := TempGenJournalLine."Applies-to Doc. Type"::Invoice;
            TempGenJournalLine."Applies-to Doc. No." := MNIPayment."Invoice No.";
        end;
        GenJnlPostLine.RunWithCheck(TempGenJournalLine);

        MNIPayment."Receipt Posted" := true;
        MNIPayment."Posted Document No." := DocumentNo;
        MNIPayment."Last Error" := '';
        // One rule for overpayment after a part payment, a payment discount, and a race with another payment.
        if not IsFullyApplied(MNIPayment."Customer No.", DocumentNo) then
            MNIPayment.SetReview(NotAppliedMsg);
    end;

    local procedure IsFullyApplied(CustomerNo: Code[20]; DocumentNo: Code[20]): Boolean
    var
        PaymentEntry: Record "Cust. Ledger Entry";
    begin
        PaymentEntry.SetRange("Customer No.", CustomerNo);
        PaymentEntry.SetRange("Document Type", PaymentEntry."Document Type"::Payment);
        PaymentEntry.SetRange("Document No.", DocumentNo);
        PaymentEntry.SetAutoCalcFields("Remaining Amount");
        if not PaymentEntry.FindFirst() then
            exit(false);
        exit(PaymentEntry."Remaining Amount" = 0);
    end;
}
