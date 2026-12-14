namespace MONEI.Payments;

using Microsoft.Finance.Currency;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Foundation.Address;
using Microsoft.Foundation.Company;
using Microsoft.Sales.Customer;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using System.DateTime;
using System.Email;
using System.Environment;
using System.Globalization;

/// <summary>
/// The MONEI payment links of posted sales invoices.
/// </summary>
codeunit 70500003 "MONEI Payments"
{
    Access = Internal;
    TableNo = "MONEI Payment";

    var
        EURTok: Label 'EUR', Locked = true;
        OrderIdCharsTok: Label 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@./#&+-', Locked = true;
        Base36DigitsTok: Label '0123456789abcdefghijklmnopqrstuvwxyz', Locked = true;
        NotificationIdTok: Label 'f3a6c1e2-6b7d-4e55-9a51-2f0c8d7b4a10', Locked = true;
        TelemetryCategoryTok: Label 'MONEI', Locked = true;
        NoLinkTelemetryTxt: Label 'No MONEI payment link on the invoice: %1', Locked = true, Comment = '%1 = the reason code';
        DescriptionTxt: Label 'Invoice %1', Comment = '%1 = the posted sales invoice number';
        NoLinkMsg: Label 'Invoice %1 has no MONEI payment link. %2', Comment = '%1 = the posted sales invoice number, %2 = the reason';
        NotEURMsg: Label 'MONEI payment links are only for invoices in EUR.';
        AmountTooHighMsg: Label 'The amount is above EUR 100,000.00, the maximum of a MONEI payment.';
        CancelRefusedMsg: Label 'MONEI did not cancel the old payment link, and its amount is no longer the remaining amount. Try again later.';
        MONEIErr: Label 'MONEI answered with status %1: %2', Comment = '%1 = the HTTP status code, %2 = the error message from MONEI';
        MalformedResponseErr: Label 'The answer from MONEI was not complete. Try again later.';
        PostingFailedMsg: Label 'The receipt could not be posted. Fix the cause in Last Error, then clear the review.';

    /// <summary>
    /// Runs Sync for the row. The sync job runs it through Codeunit.Run, so an error in one row never stops the other rows.
    /// </summary>
    trigger OnRun()
    begin
        Sync(Rec);
    end;

    /// <summary>
    /// Returns the MONEI payment link to print on the invoice, or '' when the invoice gets no link.
    /// Never raises on a MONEI error: it sends a notification and returns ''.
    /// </summary>
    [InherentPermissions(PermissionObjectType::TableData, Database::"MONEI Payment", 'RIM')]
    procedure GetLink(SalesInvoiceHeader: Record "Sales Invoice Header"): Text
    var
        MONEISetup: Record "MONEI Setup";
        CustLedgerEntry: Record "Cust. Ledger Entry";
        MONEIPayment: Record "MONEI Payment";
    begin
        if not MONEISetup.Get() then
            exit('');
        if not MONEISetup.Enabled or not MONEISetup.HasAPIKey() then
            exit('');

        // Serializes the renders of one invoice: Send by Email renders it twice and Post and Send three times.
        SalesInvoiceHeader.ReadIsolation := IsolationLevel::UpdLock;
        if not SalesInvoiceHeader.Get(SalesInvoiceHeader."No.") then
            exit('');

        if not FindPayableInvoiceEntry(SalesInvoiceHeader, CustLedgerEntry) then
            exit('');
        if not IsEUR(CustLedgerEntry."Currency Code") then begin
            NotifyNoLink(SalesInvoiceHeader."No.", NotEURMsg, 'Currency');
            exit('');
        end;
        // The MONEI maximum of one payment, as in AmountTooHighMsg.
        if CustLedgerEntry."Remaining Amount" > 100000 then begin
            NotifyNoLink(SalesInvoiceHeader."No.", AmountTooHighMsg, 'Amount');
            exit('');
        end;

        MONEIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        MONEIPayment.SetRange("Live Mode", MONEISetup."Key Live Mode");
        MONEIPayment.SetOpenFilter();
        if not MONEIPayment.FindLast() then
            exit(CreateLink(SalesInvoiceHeader, CustLedgerEntry, MONEISetup));
        if MONEIPayment."Needs Review" then
            exit('');

        case MONEIPayment.Status of
            MONEIPayment.Status::Pending:
                begin
                    if IsReusable(MONEIPayment, CustLedgerEntry."Remaining Amount") then
                        exit(MONEIPayment.Link);
                    exit(RenewLink(SalesInvoiceHeader, CustLedgerEntry, MONEISetup, MONEIPayment));
                end;
            MONEIPayment.Status::"Pending Processing":
                exit(MONEIPayment.Link);
        end;
        exit('');
    end;

    /// <summary>
    /// Reads the payment at MONEI and settles the row: it closes the row, flags it for review, cancels a link that the invoice
    /// no longer matches, or posts the customer payment. Call it only outside a write transaction: it commits after each phase.
    /// </summary>
    procedure Sync(var MONEIPayment: Record "MONEI Payment")
    var
        CurrentPayment: Record "MONEI Payment";
    begin
        // The caller's record may be stale: the job and Check now can sync the same row.
        if not CurrentPayment.Get(MONEIPayment."Entry No.") then
            exit;
        if CurrentPayment.IsOpen() and not CurrentPayment."Needs Review" then
            // After a failed status read, the receipt waits: a MONEI outage must not flag paid rows for review.
            if CheckStatus(CurrentPayment) then
                PostDueReceipt(MONEIPayment."Entry No.");
        if MONEIPayment.Get(MONEIPayment."Entry No.") then;
    end;

    // Phase 1: reads the status at MONEI and settles the row. Commits.
    local procedure CheckStatus(var CurrentPayment: Record "MONEI Payment") IsStatusRead: Boolean
    var
        EntryNo: Integer;
    begin
        EntryNo := CurrentPayment."Entry No.";
        ClearLastError();
        IsStatusRead := Codeunit.Run(Codeunit::"MONEI Sync Status", CurrentPayment);
        if IsStatusRead then
            FinishCheck(EntryNo, '')
        else
            FinishCheck(EntryNo, GetLastErrorText());
        Commit();
    end;

    // Phase 2: posts the receipt when the row is due for one. Commits only then.
    local procedure PostDueReceipt(EntryNo: Integer)
    var
        ReceiptPayment: Record "MONEI Payment";
        MONEIPostReceipt: Codeunit "MONEI Post Receipt";
        Response: JsonObject;
        MONEIStatus: Enum "MONEI Payment Status";
    begin
        if not ReceiptPayment.Get(EntryNo) then
            exit;
        if not IsReceiptDue(ReceiptPayment) then
            exit;
        // Read again, before the row lock: the payment may have been refunded since phase 1.
        ClearLastError();
        if TryFetchPayment(ReceiptPayment."Payment Id", Response, MONEIStatus) then begin
            MONEIPostReceipt.SetPayment(MONEIStatus, Response);
            if not MONEIPostReceipt.Run(ReceiptPayment) then
                FlagPostingError(EntryNo, GetLastErrorText());
        end else
            FinishCheck(EntryNo, GetLastErrorText());
        Commit();
    end;

    /// <summary>
    /// Reads the payment at MONEI. Raises an error when MONEI cannot be reached, answers with an error or answers with no status.
    /// A 404 gives Not Found: the payment is not in the account of the current API key.
    /// </summary>
    procedure FetchPayment(PaymentId: Text; var Response: JsonObject): Enum "MONEI Payment Status"
    var
        MONEIAPIClient: Codeunit "MONEI API Client";
        MONEIStatus: Enum "MONEI Payment Status";
        StatusText: Text;
        StatusCode: Integer;
    begin
        StatusCode := MONEIAPIClient.GetPayment(PaymentId, Response);
        if StatusCode = 404 then
            exit(MONEIStatus::"Not Found");
        if not IsSuccessStatusCode(StatusCode) then
            Error(MONEIErr, StatusCode, GetMONEIErrorMessage(Response));
        if not GetJsonText(Response, '$.status', StatusText) then
            Error(MalformedResponseErr);
        exit(ToPaymentStatus(StatusText));
    end;

    // Only the HTTP call and the reading of its answer: FetchPayment writes nothing.
    [TryFunction]
    local procedure TryFetchPayment(PaymentId: Text; var Response: JsonObject; var MONEIStatus: Enum "MONEI Payment Status")
    begin
        MONEIStatus := FetchPayment(PaymentId, Response);
    end;

    /// <summary>
    /// True while the link still matches the invoice: the invoice entry is open, not sent to Cartera, and has the row's amount left.
    /// </summary>
    procedure IsLinkCurrent(MONEIPayment: Record "MONEI Payment"): Boolean
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        CustLedgerEntry: Record "Cust. Ledger Entry";
    begin
        if not SalesInvoiceHeader.Get(MONEIPayment."Invoice No.") then
            exit(false);
        if not FindPayableInvoiceEntry(SalesInvoiceHeader, CustLedgerEntry) then
            exit(false);
        exit(CustLedgerEntry."Remaining Amount" = MONEIPayment.Amount);
    end;

    procedure ToMinorUnits(Amount: Decimal) MinorUnits: Integer
    begin
        Evaluate(MinorUnits, Format(Round(Amount * 100, 1), 0, 9));
    end;

    local procedure IsReceiptDue(MONEIPayment: Record "MONEI Payment"): Boolean
    begin
        if MONEIPayment."Receipt Posted" or MONEIPayment."Needs Review" then
            exit(false);
        exit(MONEIPayment.Status in [MONEIPayment.Status::Succeeded, MONEIPayment.Status::"Paid Out"]);
    end;

    // A failed step rolled back its writes, so the row is read again before Sync writes the result.
    // A successful phase 1 clears Last Error itself, under its lock.
    local procedure FinishCheck(EntryNo: Integer; ErrorText: Text)
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        MONEIPayment.ReadIsolation := IsolationLevel::UpdLock;
        if not MONEIPayment.Get(EntryNo) then
            exit;
        if (ErrorText <> '') and not MONEIPayment."Receipt Posted" then
            MONEIPayment."Last Error" := CopyStr(ErrorText, 1, MaxStrLen(MONEIPayment."Last Error"));
        MONEIPayment."Next Check At" := GetNextCheckAt(MONEIPayment."Created At");
        MONEIPayment.Modify();
    end;

    // A posting error does not go away by itself (a closed period, a blocked customer), so the row stops until a user clears it.
    local procedure FlagPostingError(EntryNo: Integer; ErrorText: Text)
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        MONEIPayment.ReadIsolation := IsolationLevel::UpdLock;
        if not MONEIPayment.Get(EntryNo) then
            exit;
        // Another sync may have posted the receipt while this one waited for the row lock and failed.
        if MONEIPayment."Receipt Posted" then
            exit;
        MONEIPayment.SetReview(PostingFailedMsg);
        MONEIPayment."Last Error" := CopyStr(ErrorText, 1, MaxStrLen(MONEIPayment."Last Error"));
        MONEIPayment.Modify();
    end;

    // Links under 7 days old are checked every 5 minutes, older ones every hour.
    local procedure GetNextCheckAt(CreatedAt: DateTime): DateTime
    begin
        if CreatedAt > AddDays(CurrentDateTime(), -7) then
            exit(AddMinutes(CurrentDateTime(), 5));
        exit(AddMinutes(CurrentDateTime(), 60));
    end;

    local procedure RenewLink(SalesInvoiceHeader: Record "Sales Invoice Header"; CustLedgerEntry: Record "Cust. Ledger Entry"; MONEISetup: Record "MONEI Setup"; var MONEIPayment: Record "MONEI Payment"): Text
    var
        MONEIStatus: Enum "MONEI Payment Status";
    begin
        if not ReadStatus(SalesInvoiceHeader."No.", MONEIPayment."Payment Id", MONEIStatus) then
            exit('');

        if MONEIStatus = MONEIStatus::Pending then begin
            if CancelPayment(MONEIPayment."Payment Id") then begin
                UpdateRow(MONEIPayment, MONEIStatus::Canceled, 0DT);
                exit(CreateLink(SalesInvoiceHeader, CustLedgerEntry, MONEISetup));
            end;
            // A refused cancel does not mean the buyer is paying: the payment may have ended in any status.
            if not ReadStatus(SalesInvoiceHeader."No.", MONEIPayment."Payment Id", MONEIStatus) then
                exit('');
            // An old link for another amount would make the buyer pay the wrong amount.
            if MONEIStatus = MONEIStatus::Pending then begin
                if MONEIPayment.Amount = CustLedgerEntry."Remaining Amount" then
                    exit(MONEIPayment.Link);
                NotifyNoLink(SalesInvoiceHeader."No.", CancelRefusedMsg, 'Cancel');
                exit('');
            end;
        end;

        case MONEIStatus of
            MONEIStatus::Failed, MONEIStatus::Canceled, MONEIStatus::Expired, MONEIStatus::"Not Found":
                begin
                    UpdateRow(MONEIPayment, MONEIStatus, 0DT);
                    exit(CreateLink(SalesInvoiceHeader, CustLedgerEntry, MONEISetup));
                end;
            MONEIStatus::"Pending Processing":
                begin
                    UpdateRow(MONEIPayment, MONEIStatus, 0DT);
                    exit(MONEIPayment.Link);
                end;
        end;

        // Paid, refunded or unknown: only Sync settles it, so it is checked at once. GetLink never posts.
        UpdateRow(MONEIPayment, MONEIStatus, CurrentDateTime());
        exit('');
    end;

    local procedure CreateLink(SalesInvoiceHeader: Record "Sales Invoice Header"; CustLedgerEntry: Record "Cust. Ledger Entry"; MONEISetup: Record "MONEI Setup"): Text
    var
        MONEIPayment: Record "MONEI Payment";
        Response: JsonObject;
        OrderId: Text;
        PaymentId: Text;
        Link: Text;
        ExpiresAt: DateTime;
        StatusCode: Integer;
        IsLiveMode: Boolean;
    begin
        OrderId := BuildOrderId(SalesInvoiceHeader."No.");
        ExpiresAt := GetExpiry(CustLedgerEntry."Due Date", MONEISetup."Link Grace Days");

        if not TryCreatePayment(BuildCreateBody(SalesInvoiceHeader, CustLedgerEntry."Remaining Amount", OrderId, ExpiresAt), Response, StatusCode) then begin
            NotifyNoLink(SalesInvoiceHeader."No.", GetLastErrorText(), 'CreateRequest');
            exit('');
        end;
        if not IsSuccessStatusCode(StatusCode) then begin
            NotifyNoLink(SalesInvoiceHeader."No.", StrSubstNo(MONEIErr, StatusCode, GetMONEIErrorMessage(Response)), 'CreateStatus');
            exit('');
        end;
        if not ReadCreatedPayment(Response, PaymentId, Link, IsLiveMode) then begin
            NotifyNoLink(SalesInvoiceHeader."No.", MalformedResponseErr, 'CreateResponse');
            exit('');
        end;

        MONEIPayment.Init();
        MONEIPayment."Payment Id" := CopyStr(PaymentId, 1, MaxStrLen(MONEIPayment."Payment Id"));
        MONEIPayment."Order Id" := CopyStr(OrderId, 1, MaxStrLen(MONEIPayment."Order Id"));
        MONEIPayment."Invoice No." := SalesInvoiceHeader."No.";
        MONEIPayment."Customer No." := SalesInvoiceHeader."Bill-to Customer No.";
        MONEIPayment.Amount := CustLedgerEntry."Remaining Amount";
        MONEIPayment.Status := MONEIPayment.Status::Pending;
        MONEIPayment.Link := CopyStr(Link, 1, MaxStrLen(MONEIPayment.Link));
        MONEIPayment."Expires At" := ExpiresAt;
        MONEIPayment."Live Mode" := IsLiveMode;
        MONEIPayment."Next Check At" := AddMinutes(CurrentDateTime(), 5);
        MONEIPayment.Insert(true);
        exit(Link);
    end;

    local procedure BuildCreateBody(SalesInvoiceHeader: Record "Sales Invoice Header"; Amount: Decimal; OrderId: Text; ExpiresAt: DateTime) Body: JsonObject
    var
        Company: Record Company;
        UnixTimestamp: Codeunit "Unix Timestamp";
        CustomerJson: JsonObject;
        BillingDetailsJson: JsonObject;
        AddressJson: JsonObject;
        MetadataJson: JsonObject;
        Email: Text;
        Country: Text;
    begin
        Body.Add('amount', ToMinorUnits(Amount));
        Body.Add('currency', EURTok);
        Body.Add('orderId', OrderId);
        Body.Add('description', GetDescription(SalesInvoiceHeader));
        Body.Add('expireAt', UnixTimestamp.CreateTimestampSeconds(ExpiresAt));
        // Without this, a buyer who reopens a failed link is sent to a payment that BC does not track.
        Body.Add('autoRecover', false);

        Email := GetCustomerEmail(SalesInvoiceHeader."Bill-to Customer No.");
        if Email <> '' then
            CustomerJson.Add('email', Email);
        if SalesInvoiceHeader."Bill-to Name" <> '' then
            CustomerJson.Add('name', SalesInvoiceHeader."Bill-to Name");
        if CustomerJson.Keys().Count() > 0 then
            Body.Add('customer', CustomerJson);

        // MONEI routes on the billing country case-sensitively, so it must be ISO upper case.
        Country := GetBillingCountry(SalesInvoiceHeader."Bill-to Country/Region Code");
        if Country <> '' then begin
            AddressJson.Add('country', Country);
            BillingDetailsJson.Add('address', AddressJson);
            Body.Add('billingDetails', BillingDetailsJson);
        end;

        if Company.Get(CompanyName()) then
            MetadataJson.Add('bcCompanyId', LowerCase(Format(Company.Id, 0, 4)));
        MetadataJson.Add('bcInvoiceNo', SalesInvoiceHeader."No.");
        Body.Add('metadata', MetadataJson);
    end;

    // The buyer reads the description on the MONEI page, so it follows the invoice language, like the link caption.
    local procedure GetDescription(SalesInvoiceHeader: Record "Sales Invoice Header") Description: Text
    var
        Language: Codeunit Language;
        CurrentLanguageId: Integer;
    begin
        CurrentLanguageId := GlobalLanguage();
        GlobalLanguage(Language.GetLanguageIdOrDefault(SalesInvoiceHeader."Language Code"));
        Description := StrSubstNo(DescriptionTxt, SalesInvoiceHeader."No.");
        GlobalLanguage(CurrentLanguageId);
    end;

    procedure FindPayableInvoiceEntry(SalesInvoiceHeader: Record "Sales Invoice Header"; var CustLedgerEntry: Record "Cust. Ledger Entry"): Boolean
    begin
        CustLedgerEntry.SetRange("Customer No.", SalesInvoiceHeader."Bill-to Customer No.");
        CustLedgerEntry.SetRange("Posting Date", SalesInvoiceHeader."Posting Date");
        CustLedgerEntry.SetRange("Document Type", CustLedgerEntry."Document Type"::Invoice);
        CustLedgerEntry.SetRange("Document No.", SalesInvoiceHeader."No.");
        CustLedgerEntry.SetAutoCalcFields("Remaining Amount");
        if not CustLedgerEntry.FindFirst() then
            exit(false);
        // Cartera bills close the invoice entry, so a closed entry also covers an invoice turned into bills.
        if not CustLedgerEntry.Open or (CustLedgerEntry."Remaining Amount" <= 0) then
            exit(false);
        exit(not IsSentToCartera(CustLedgerEntry));
    end;

    // Document Situation (7000001) exists only in the ES base app, so it is read by number.
    local procedure IsSentToCartera(CustLedgerEntry: Record "Cust. Ledger Entry"): Boolean
    var
        EntryRecordRef: RecordRef;
        SituationFieldRef: FieldRef;
        DocumentSituationFieldNo: Integer;
    begin
        DocumentSituationFieldNo := 7000001;
        EntryRecordRef.GetTable(CustLedgerEntry);
        if not EntryRecordRef.FieldExist(DocumentSituationFieldNo) then
            exit(false);
        SituationFieldRef := EntryRecordRef.Field(DocumentSituationFieldNo);
        exit(not (DelChr(Format(SituationFieldRef.Value(), 0, 9)) in ['', '0']));
    end;

    local procedure IsEUR(CurrencyCode: Code[10]): Boolean
    var
        GeneralLedgerSetup: Record "General Ledger Setup";
        Currency: Record Currency;
    begin
        if CurrencyCode = '' then begin
            if not GeneralLedgerSetup.Get() then
                exit(false);
            exit(GeneralLedgerSetup."LCY Code" = EURTok);
        end;
        if not Currency.Get(CurrencyCode) then
            exit(false);
        if Currency."ISO Code" <> '' then
            exit(Currency."ISO Code" = EURTok);
        exit(Currency.Code = EURTok);
    end;

    local procedure IsReusable(MONEIPayment: Record "MONEI Payment"; RemainingAmount: Decimal): Boolean
    begin
        exit((MONEIPayment.Amount = RemainingAmount) and (MONEIPayment."Expires At" >= AddDays(CurrentDateTime(), 1)));
    end;

    local procedure ReadStatus(InvoiceNo: Code[20]; PaymentId: Text; var MONEIStatus: Enum "MONEI Payment Status"): Boolean
    var
        Response: JsonObject;
    begin
        if TryFetchPayment(PaymentId, Response, MONEIStatus) then
            exit(true);
        NotifyNoLink(InvoiceNo, GetLastErrorText(), 'Get');
        exit(false);
    end;

    procedure CancelPayment(PaymentId: Text): Boolean
    var
        Response: JsonObject;
        StatusCode: Integer;
    begin
        if not TryCancelPayment(PaymentId, Response, StatusCode) then
            exit(false);
        exit(IsSuccessStatusCode(StatusCode));
    end;

    local procedure UpdateRow(var MONEIPayment: Record "MONEI Payment"; NewStatus: Enum "MONEI Payment Status"; NextCheckAt: DateTime)
    begin
        MONEIPayment.ReadIsolation := IsolationLevel::UpdLock;
        MONEIPayment.Get(MONEIPayment."Entry No.");
        if NewStatus = NewStatus::"Not Found" then
            MONEIPayment.SetNotFound()
        else
            MONEIPayment.Status := NewStatus;
        if NextCheckAt <> 0DT then
            MONEIPayment."Next Check At" := NextCheckAt;
        MONEIPayment.Modify();
    end;

    local procedure ToPaymentStatus(StatusText: Text): Enum "MONEI Payment Status"
    var
        MONEIStatus: Enum "MONEI Payment Status";
    begin
        case StatusText of
            'PENDING':
                exit(MONEIStatus::Pending);
            'PENDING_PROCESSING':
                exit(MONEIStatus::"Pending Processing");
            'AUTHORIZED':
                exit(MONEIStatus::Authorized);
            'SUCCEEDED':
                exit(MONEIStatus::Succeeded);
            'PAID_OUT':
                exit(MONEIStatus::"Paid Out");
            'FAILED':
                exit(MONEIStatus::Failed);
            'CANCELED':
                exit(MONEIStatus::Canceled);
            'EXPIRED':
                exit(MONEIStatus::Expired);
            'REFUNDED':
                exit(MONEIStatus::Refunded);
            'PARTIALLY_REFUNDED':
                exit(MONEIStatus::"Partially Refunded");
        end;
        exit(MONEIStatus::Unknown);
    end;

    local procedure ReadCreatedPayment(Response: JsonObject; var PaymentId: Text; var Link: Text; var IsLiveMode: Boolean): Boolean
    var
        MONEIPayment: Record "MONEI Payment";
        Token: JsonToken;
        LiveModeText: Text;
    begin
        if not GetJsonText(Response, '$.id', PaymentId) then
            exit(false);
        if not GetJsonText(Response, '$.nextAction.redirectUrl', Link) then
            exit(false);
        if (StrLen(PaymentId) > MaxStrLen(MONEIPayment."Payment Id")) or (StrLen(Link) > MaxStrLen(MONEIPayment.Link)) then
            exit(false);
        if not Response.SelectToken('$.livemode', Token) then
            exit(false);
        Token.WriteTo(LiveModeText);
        if not (LiveModeText in ['true', 'false']) then
            exit(false);
        IsLiveMode := LiveModeText = 'true';
        exit(true);
    end;

    procedure GetJsonText(Response: JsonObject; Path: Text; var Value: Text): Boolean
    var
        Token: JsonToken;
    begin
        Value := '';
        if not Response.SelectToken(Path, Token) then
            exit(false);
        if not Token.IsValue() then
            exit(false);
        if Token.AsValue().IsNull() then
            exit(false);
        Value := Token.AsValue().AsText();
        exit(Value <> '');
    end;

    local procedure GetMONEIErrorMessage(Response: JsonObject) ErrorMessage: Text
    begin
        GetJsonText(Response, '$.message', ErrorMessage);
    end;

    local procedure GetCustomerEmail(CustomerNo: Code[20]): Text
    var
        Customer: Record Customer;
        MailManagement: Codeunit "Mail Management";
        Part: Text;
        Address: Text;
    begin
        if not Customer.Get(CustomerNo) then
            exit('');
        foreach Part in Customer."E-Mail".Replace(',', ';').Split(';') do begin
            Address := Part.Trim();
            if Address <> '' then
                if MailManagement.CheckValidEmailAddress(Address) then
                    exit(Address);
        end;
        exit('');
    end;

    local procedure GetBillingCountry(BillToCountryCode: Code[10]): Text
    var
        CountryRegion: Record "Country/Region";
        CompanyInformation: Record "Company Information";
        CountryCode: Code[10];
    begin
        CountryCode := BillToCountryCode;
        if CountryCode = '' then
            if CompanyInformation.Get() then
                CountryCode := CompanyInformation."Country/Region Code";
        if CountryCode = '' then
            exit('');
        if not CountryRegion.Get(CountryCode) then
            exit('');
        exit(UpperCase(CountryRegion."ISO Code"));
    end;

    // <sanitized invoice no.>-<base36 unix milliseconds>: MONEI blocks a paid orderId, and a fresh database repeats invoice numbers.
    local procedure BuildOrderId(InvoiceNo: Code[20]): Text
    var
        UnixTimestamp: Codeunit "Unix Timestamp";
        Character: Text;
        OrderId: Text;
        Index: Integer;
    begin
        for Index := 1 to StrLen(InvoiceNo) do begin
            Character := CopyStr(InvoiceNo, Index, 1);
            if StrPos(OrderIdCharsTok, Character) = 0 then
                Character := '-';
            OrderId += Character;
        end;
        exit(OrderId + '-' + ToBase36(UnixTimestamp.CreateTimestampMilliseconds(CurrentDateTime())));
    end;

    local procedure ToBase36(Value: BigInteger): Text
    var
        Digits: Text;
        DigitIndex: Integer;
    begin
        repeat
            Evaluate(DigitIndex, Format(Value mod 36, 0, 9));
            Digits := CopyStr(Base36DigitsTok, DigitIndex + 1, 1) + Digits;
            Value := Value div 36;
        until Value = 0;
        exit(Digits);
    end;

    // Due date + grace days, never earlier than 7 days (MONEI refuses a past expiry) nor later than 90 days (MONEI deletes rows after 6 months).
    local procedure GetExpiry(DueDate: Date; GraceDays: Integer): DateTime
    var
        Days: Integer;
    begin
        if DueDate = 0D then
            DueDate := Today();
        Days := DueDate + GraceDays - Today();
        if Days < 7 then
            Days := 7;
        if Days > 90 then
            Days := 90;
        exit(AddDays(CurrentDateTime(), Days));
    end;

    local procedure AddDays(Value: DateTime; Days: Integer): DateTime
    var
        Milliseconds: BigInteger;
    begin
        Milliseconds := 86400000;
        Milliseconds := Milliseconds * Days;
        exit(Value + Milliseconds);
    end;

    local procedure AddMinutes(Value: DateTime; Minutes: Integer): DateTime
    begin
        exit(Value + Minutes * 60000);
    end;

    local procedure IsSuccessStatusCode(StatusCode: Integer): Boolean
    begin
        exit((StatusCode >= 200) and (StatusCode <= 299));
    end;

    local procedure NotifyNoLink(InvoiceNo: Code[20]; Reason: Text; TelemetryReason: Text)
    var
        NoLinkNotification: Notification;
        NotificationId: Guid;
    begin
        Session.LogMessage('0000MON', StrSubstNo(NoLinkTelemetryTxt, TelemetryReason), Verbosity::Warning,
            DataClassification::SystemMetadata, TelemetryScope::ExtensionPublisher, 'Category', TelemetryCategoryTok);
        if not GuiAllowed() then
            exit;
        // One id for all: email renders an invoice twice, and each render must replace the notification, not add one.
        Evaluate(NotificationId, NotificationIdTok);
        NoLinkNotification.Id(NotificationId);
        NoLinkNotification.Message(StrSubstNo(NoLinkMsg, InvoiceNo, Reason));
        NoLinkNotification.Scope(NotificationScope::LocalScope);
        NoLinkNotification.Send();
    end;

    // Only the HTTP calls run in a TryFunction, and they write nothing: on-premises, a database write in a TryFunction is an error.
    [TryFunction]
    local procedure TryCreatePayment(Body: JsonObject; var Response: JsonObject; var StatusCode: Integer)
    var
        MONEIAPIClient: Codeunit "MONEI API Client";
    begin
        StatusCode := MONEIAPIClient.CreatePayment(Body, Response);
    end;

    [TryFunction]
    local procedure TryCancelPayment(PaymentId: Text; var Response: JsonObject; var StatusCode: Integer)
    var
        MONEIAPIClient: Codeunit "MONEI API Client";
    begin
        StatusCode := MONEIAPIClient.CancelPayment(PaymentId, Response);
    end;
}
