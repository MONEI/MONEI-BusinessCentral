namespace MONEI.Payments.E2E;

using Microsoft.Bank.BankAccount;
using Microsoft.Finance.GeneralLedger.Journal;
using Microsoft.Foundation.Company;
using Microsoft.Foundation.NoSeries;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using System.Email;
using System.Environment.Configuration;
using System.Security.AccessControl;
using System.Utilities;

/// <summary>
/// Setup steps and test data for the disposable e2e container. The e2e workflow runs Configure through
/// Invoke-NavContainerCodeunit; the helper page runs the rest. It never calls MONEI Payments: the specs drive
/// the app only through the web client.
/// </summary>
codeunit 70500960 "MONEI E2E Helper"
{
    var
        MONEIAppIdTok: Label '6e933e1e-4c39-43a0-8f44-d4c45f689ec8', Locked = true;
        SmtpAccountNameTok: Label 'e2e smtp4dev', Locked = true;
        SenderAddressTok: Label 'bc@e2e.test', Locked = true;
        E2ECodeTok: Label 'MONEIE2E', Locked = true;
        NoBankAccountErr: Label 'No LCY bank account with a posting group in the demo data to copy.', Locked = true;

    procedure Configure(SmtpServer: Text)
    begin
        AllowHttpClientRequests();
        CreateSmtpAccount(SmtpServer);
        CreateClearingBankAccount();
        CreatePaymentNos();
        CreatePaymentMethod();
        SetCompanyPaymentInfo();
        TurnOffTeachingTips();
        WarmUpInvoiceRendering();
    end;

    procedure CreatePostedInvoice(AmountInclVAT: Decimal; CustomerEmail: Text[80]): Text
    var
        MONEIE2EInvoice: Codeunit "MONEI E2E Invoice";
    begin
        MONEIE2EInvoice.SetInvoice(AmountInclVAT, CustomerEmail);
        if not MONEIE2EInvoice.Run() then
            exit('Failed: ' + GetLastErrorText());
        exit('Posted: ' + MONEIE2EInvoice.GetPostedInvoiceNo());
    end;

    /// <summary>
    /// What the specs assert in BC, as JSON: the MONEI Payment rows of the invoice (newest last) and the
    /// customer ledger entries of the invoice and of the posted receipt.
    /// </summary>
    procedure ReadInvoiceState(InvoiceNo: Code[20]): Text
    var
        CustLedgerEntry: Record "Cust. Ledger Entry";
        MONEIPaymentRef: RecordRef;
        State: JsonObject;
        Rows: JsonArray;
        StateText: Text;
    begin
        // Table 70500001 "MONEI Payment" is internal to MONEI Payments, so the helper reads it through RecordRef.
        MONEIPaymentRef.Open(70500001);
        // Reads default to ReadUncommitted, which would show another session's row before it commits.
        MONEIPaymentRef.ReadIsolation := IsolationLevel::ReadCommitted;
        MONEIPaymentRef.Field(4).SetRange(InvoiceNo);
        if MONEIPaymentRef.FindSet() then
            repeat
                Rows.Add(ReadPaymentRow(MONEIPaymentRef));
            until MONEIPaymentRef.Next() = 0;
        State.Add('rows', Rows);
        State.Add('invoice', ReadEntry(CustLedgerEntry."Document Type"::Invoice, InvoiceNo));
        State.WriteTo(StateText);
        exit(StateText);
    end;

    local procedure ReadPaymentRow(MONEIPaymentRef: RecordRef) Row: JsonObject
    var
        CustLedgerEntry: Record "Cust. Ledger Entry";
        IsReceiptPosted: Boolean;
        IsReviewNeeded: Boolean;
        PostedDocumentNo: Code[20];
    begin
        // Fields: 2 Payment Id, 7 Status, 8 Link, 13 Receipt Posted, 14 Posted Document No., 15 Needs Review,
        // 16 Review Reason, 17 Last Error.
        IsReceiptPosted := MONEIPaymentRef.Field(13).Value();
        IsReviewNeeded := MONEIPaymentRef.Field(15).Value();
        PostedDocumentNo := MONEIPaymentRef.Field(14).Value();
        Row.Add('paymentId', Format(MONEIPaymentRef.Field(2).Value()));
        Row.Add('status', Format(MONEIPaymentRef.Field(7).Value()));
        Row.Add('link', Format(MONEIPaymentRef.Field(8).Value()));
        Row.Add('receiptPosted', IsReceiptPosted);
        Row.Add('postedDocumentNo', PostedDocumentNo);
        Row.Add('needsReview', IsReviewNeeded);
        Row.Add('reviewReason', Format(MONEIPaymentRef.Field(16).Value()));
        Row.Add('lastError', Format(MONEIPaymentRef.Field(17).Value()));
        Row.Add('receipt', ReadEntry(CustLedgerEntry."Document Type"::Payment, PostedDocumentNo));
    end;

    local procedure ReadEntry(DocumentType: Enum "Gen. Journal Document Type"; DocumentNo: Code[20]) Entry: JsonObject
    var
        CustLedgerEntry: Record "Cust. Ledger Entry";
    begin
        if DocumentNo = '' then
            exit;
        CustLedgerEntry.SetRange("Document Type", DocumentType);
        CustLedgerEntry.SetRange("Document No.", DocumentNo);
        if not CustLedgerEntry.FindFirst() then
            exit;
        CustLedgerEntry.CalcFields("Remaining Amount");
        Entry.Add('entryNo', CustLedgerEntry."Entry No.");
        Entry.Add('open', CustLedgerEntry.Open);
        Entry.Add('remainingAmount', CustLedgerEntry."Remaining Amount");
        Entry.Add('closedByEntryNo', CustLedgerEntry."Closed by Entry No.");
    end;

    local procedure AllowHttpClientRequests()
    var
        NAVAppSetting: Record "NAV App Setting";
        AppId: Guid;
    begin
        Evaluate(AppId, MONEIAppIdTok);
        if not NAVAppSetting.Get(AppId) then begin
            NAVAppSetting.Init();
            NAVAppSetting."App ID" := AppId;
            NAVAppSetting.Insert();
        end;
        NAVAppSetting."Allow HttpClient Requests" := true;
        NAVAppSetting.Modify();
    end;

    local procedure CreateSmtpAccount(SmtpServer: Text)
    var
        TempEmailAccount: Record "Email Account" temporary;
        EmailAccount: Codeunit "Email Account";
        EmailScenario: Codeunit "Email Scenario";
        SmtpAccountRef: RecordRef;
        AccountId: Guid;
    begin
        // Table 4511 "SMTP Account" is internal to the SMTP connector app, so it is written through RecordRef.
        // Fields: 1 Id, 2 Name, 3 Server, 6 Server Port, 7 Secure Connection, 10 Email Address, 11 Sender Name,
        // 13 Authentication Type (1 = Anonymous).
        AccountId := CreateGuid();
        SmtpAccountRef.Open(4511);
        SmtpAccountRef.Init();
        SmtpAccountRef.Field(1).Value := AccountId;
        SmtpAccountRef.Field(2).Value := SmtpAccountNameTok;
        SmtpAccountRef.Field(3).Value := SmtpServer;
        SmtpAccountRef.Field(6).Value := 2525;
        SmtpAccountRef.Field(7).Value := false;
        SmtpAccountRef.Field(10).Value := SenderAddressTok;
        SmtpAccountRef.Field(11).Value := SmtpAccountNameTok;
        SmtpAccountRef.Field(13).Value := 1;
        SmtpAccountRef.Insert();

        EmailAccount.GetAllAccounts(false, TempEmailAccount);
        TempEmailAccount.SetRange("Account Id", AccountId);
        TempEmailAccount.FindFirst();
        EmailScenario.SetDefaultEmailAccount(TempEmailAccount);
    end;

    // A copy of a demo bank account, so the receipt's balancing entry has a posting group.
    local procedure CreateClearingBankAccount()
    var
        BankAccount: Record "Bank Account";
        TemplateBankAccount: Record "Bank Account";
    begin
        if BankAccount.Get(E2ECodeTok) then
            exit;
        TemplateBankAccount.SetRange("Currency Code", '');
        TemplateBankAccount.SetFilter("Bank Acc. Posting Group", '<>%1', '');
        if not TemplateBankAccount.FindFirst() then
            Error(NoBankAccountErr);
        BankAccount := TemplateBankAccount;
        BankAccount."No." := E2ECodeTok;
        BankAccount.Name := 'MONEI e2e clearing';
        BankAccount.Insert();
    end;

    local procedure CreatePaymentNos()
    var
        NoSeries: Record "No. Series";
        NoSeriesLine: Record "No. Series Line";
    begin
        if NoSeries.Get(E2ECodeTok) then
            exit;
        NoSeries.Init();
        NoSeries.Code := E2ECodeTok;
        NoSeries.Description := 'MONEI e2e payments';
        NoSeries."Default Nos." := true;
        NoSeries.Insert();
        NoSeriesLine.Init();
        NoSeriesLine."Series Code" := NoSeries.Code;
        NoSeriesLine."Line No." := 10000;
        NoSeriesLine."Starting No." := 'MPAY000001';
        NoSeriesLine."Increment-by No." := 1;
        NoSeriesLine.Open := true;
        NoSeriesLine.Insert();
    end;

    // Without bank details in Company Information, every invoice render asks to fill them in first.
    local procedure SetCompanyPaymentInfo()
    var
        CompanyInformation: Record "Company Information";
    begin
        CompanyInformation.Get();
        if CompanyInformation."Bank Name" = '' then begin
            CompanyInformation."Bank Name" := 'MONEI e2e bank';
            CompanyInformation.Modify();
        end;
    end;

    // The first invoice render in a new container took over 2 minutes in the web client (thread pool starvation),
    // longer than a spec waits. MONEI is not enabled yet, so this render creates no payment.
    local procedure WarmUpInvoiceRendering()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        TempBlob: Codeunit "Temp Blob";
        InvoiceRef: RecordRef;
        PdfOutStream: OutStream;
    begin
        SalesInvoiceHeader.FindFirst();
        SalesInvoiceHeader.SetRecFilter();
        InvoiceRef.GetTable(SalesInvoiceHeader);
        TempBlob.CreateOutStream(PdfOutStream);
        Report.SaveAs(Report::"Standard Sales - Invoice", '', ReportFormat::Pdf, PdfOutStream, InvoiceRef);
    end;

    // A teaching tip pops up on a page's first visit and can take the click meant for an action.
    local procedure TurnOffTeachingTips()
    var
        User: Record User;
        ApplicationUserSettings: Record "Application User Settings";
    begin
        if User.FindSet() then
            repeat
                if ApplicationUserSettings.Get(User."User Security ID") then begin
                    ApplicationUserSettings."Teaching Tips" := false;
                    ApplicationUserSettings.Modify();
                end else begin
                    ApplicationUserSettings.Init();
                    ApplicationUserSettings."User Security ID" := User."User Security ID";
                    ApplicationUserSettings."Teaching Tips" := false;
                    ApplicationUserSettings.Insert();
                end;
            until User.Next() = 0;
    end;

    local procedure CreatePaymentMethod()
    var
        PaymentMethod: Record "Payment Method";
    begin
        if PaymentMethod.Get(E2ECodeTok) then
            exit;
        PaymentMethod.Init();
        PaymentMethod.Code := E2ECodeTok;
        PaymentMethod.Description := 'MONEI e2e, no balancing account';
        PaymentMethod.Insert();
    end;
}
