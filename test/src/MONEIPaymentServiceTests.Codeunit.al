namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Bank.Setup;
using Microsoft.Foundation.Company;
using Microsoft.Foundation.NoSeries;
using Microsoft.Sales.Customer;
using Microsoft.Sales.Document;
using Microsoft.Sales.History;
using MONEI.Payments;
using System.IO;
using System.TestLibraries.Utilities;
using System.Utilities;

codeunit 70500901 "MONEI Payment Service Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;
    TestHttpRequestPolicy = BlockOutboundRequests;

    var
        Assert: Codeunit "Library Assert";
        LibrarySales: Codeunit "Library - Sales";
        LibraryERMCountryData: Codeunit "Library - ERM Country Data";
        LibraryLowerPermissions: Codeunit "Library - Lower Permissions";
        IsInitialized: Boolean;
        ServiceNameTok: Label 'MONEI', Locked = true;
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;

    [Test]
    procedure NewSalesInvoiceGetsMONEIInPaymentServiceSet()
    var
        SalesInvoice: TestPage "Sales Invoice";
    begin
        // Bug: no link prints in normal use.
        Initialize();

        SalesInvoice.OpenNew();

        Assert.IsTrue(ListHoldsMONEI(SalesInvoice.SelectedPayments.Value()), 'A new sales invoice must get MONEI as a payment service.');
        SalesInvoice.Close();
    end;

    [Test]
    procedure SetWithoutMONEIGetsNoMONEIReportingArgument()
    var
        Customer: Record Customer;
        MONEISetup: Record "MONEI Setup";
        SalesHeader: Record "Sales Header";
        TempPaymentServiceSetup: Record "Payment Service Setup" temporary;
        TempPaymentReportingArgument: Record "Payment Reporting Argument" temporary;
    begin
        // Bug: Available pre-set in the subscriber leaks MONEI onto invoices whose set holds only another service.
        // The set holds another record, not an empty set: BaseApp resets Available for an empty set, which hides the bug.
        Initialize();
        MONEISetup.Get();
        LibrarySales.CreateCustomer(Customer);

        SalesHeader."Payment Service Set ID" := SaveSetOf(Customer.RecordId());
        TempPaymentServiceSetup.CreateReportingArgs(TempPaymentReportingArgument, SalesHeader);

        TempPaymentReportingArgument.SetRange("Setup Record ID", MONEISetup.RecordId());
        Assert.IsTrue(TempPaymentReportingArgument.IsEmpty(), 'An invoice whose set holds only another service must not get a MONEI link.');

        // Positive control: the same document with MONEI in its set gets the argument row.
        SalesHeader."Payment Service Set ID" := SaveSetOf(MONEISetup.RecordId());
        TempPaymentServiceSetup.CreateReportingArgs(TempPaymentReportingArgument, SalesHeader);

        TempPaymentReportingArgument.SetRange("Setup Record ID", MONEISetup.RecordId());
        Assert.IsFalse(TempPaymentReportingArgument.IsEmpty(), 'An invoice whose set holds MONEI must get a MONEI link.');
    end;

    [Test]
    [HandlerFunctions('ConfirmYesHandler')]
    procedure AlwaysIncludeAddsMONEIToOpenSalesInvoice()
    var
        MONEISetup: Record "MONEI Setup";
        SalesHeader: Record "Sales Header";
    begin
        // Bug: invoices created before the toggle never get the link.
        Initialize();
        MONEISetup.Get();
        MONEISetup."Always Include on Documents" := false;
        MONEISetup.Modify();
        CreateSalesInvoice(SalesHeader);
        Assert.IsFalse(SetHoldsMONEI(SalesHeader."Payment Service Set ID"), 'Precondition: the invoice must not hold MONEI yet.');

        MONEISetup.Validate("Always Include on Documents", true);

        SalesHeader.Get(SalesHeader."Document Type", SalesHeader."No.");
        Assert.IsTrue(SetHoldsMONEI(SalesHeader."Payment Service Set ID"), 'Turning on Always Include on Documents must add MONEI to open sales invoices.');
    end;

    [Test]
    [HandlerFunctions('ConfirmYesHandler')]
    procedure EnableAfterAlwaysIncludeAddsMONEIToOpenSalesInvoice()
    var
        MONEISetup: Record "MONEI Setup";
        SalesHeader: Record "Sales Header";
        BankAccount: Record "Bank Account";
        NoSeries: Record "No. Series";
    begin
        // Bug: Always Include turned on before Enabled updates no open invoice, because BaseApp adds only enabled services, and they print with no link.
        Initialize();
        if not BankAccount.Get('MONEITEST') then begin
            BankAccount.Init();
            BankAccount."No." := 'MONEITEST';
            BankAccount.Insert();
        end;
        if not NoSeries.Get('MONEITEST') then begin
            NoSeries.Init();
            NoSeries.Code := 'MONEITEST';
            NoSeries.Insert();
        end;
        MONEISetup.Get();
        MONEISetup.SetAPIKey(TestKeyTok);
        MONEISetup.Enabled := false;
        MONEISetup."Always Include on Documents" := true;
        MONEISetup."Clearing Account Type" := MONEISetup."Clearing Account Type"::"Bank Account";
        MONEISetup."Clearing Account No." := BankAccount."No.";
        MONEISetup."Payment Nos." := NoSeries.Code;
        MONEISetup.Modify();
        CreateSalesInvoice(SalesHeader);
        SalesHeader.SetDefaultPaymentServices();
        SalesHeader.Modify();
        Assert.IsFalse(SetHoldsMONEI(SalesHeader."Payment Service Set ID"), 'Precondition: a disabled MONEI must not be added to the invoice.');

        MONEISetup.Validate(Enabled, true);

        SalesHeader.Get(SalesHeader."Document Type", SalesHeader."No.");
        Assert.IsTrue(SetHoldsMONEI(SalesHeader."Payment Service Set ID"), 'Turning on Enabled must add MONEI to open sales invoices when Always Include is on.');
    end;

    [Test]
    procedure DeletedSetupDoesNotBreakNewSalesInvoice()
    var
        MONEISetup: Record "MONEI Setup";
        SalesInvoice: TestPage "Sales Invoice";
    begin
        // Bug: one admin delete on page 1060 breaks sales document creation for every user, and leaves the key behind.
        Initialize();
        MONEISetup.Get();
        MONEISetup.SetAPIKey(TestKeyTok);

        MONEISetup.Delete(true);

        Assert.IsFalse(MONEISetup.HasAPIKey(), 'Deleting MONEI Setup must delete the API key.');
        SalesInvoice.OpenNew();
        Assert.IsFalse(ListHoldsMONEI(SalesInvoice.SelectedPayments.Value()), 'MONEI must not be offered without its setup record.');
        SalesInvoice.Close();
    end;

    // Last test of the codeunit: it lowers the permissions of the session.
    [Test]
    procedure TeamMemberCreatesQuoteAndPrintsInvoice()
    var
        MONEISetup: Record "MONEI Setup";
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesQuote: TestPage "Sales Quote";
        IsMockStartedHere: Boolean;
    begin
        // Bug: the subscriber's and BaseApp's read of the MONEI Setup record fail for users without D365 Basic - Read.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        Assert.IsTrue(SetHoldsMONEI(SalesInvoiceHeader."Payment Service Set ID"), 'Precondition: the posted invoice must hold MONEI.');
        Commit();

        IsMockStartedHere := not LibraryLowerPermissions.CanLowerPermission();
        if IsMockStartedHere then
            LibraryLowerPermissions.StartLoggingNAVPermissions();
        LibraryLowerPermissions.SetExactPermissionSet('D365 TEAM MEMBER');

        SalesQuote.OpenNew();
        Assert.IsTrue(ListHoldsMONEI(SalesQuote.SelectedPayments.Value()), 'A new sales quote must get MONEI for a team member.');
        SalesQuote.Close();

        SaveInvoiceAsPdf(SalesInvoiceHeader);

        // Negative control: the lowered set is in force.
        MONEISetup.Get();
        MONEISetup."Link Grace Days" += 1;
        asserterror MONEISetup.Modify();
        Assert.IsTrue(StrPos(GetLastErrorText(), 'MONEI Setup') > 0, StrSubstNo('A team member must not modify MONEI Setup. Error: %1', GetLastErrorText()));

        if IsMockStartedHere then
            LibraryLowerPermissions.StopLoggingNAVPermissions();
    end;

    local procedure Initialize()
    var
        MONEISetup: Record "MONEI Setup";
        CompanyInformation: Record "Company Information";
    begin
        if not MONEISetup.Get() then begin
            MONEISetup.Init();
            MONEISetup.Insert();
        end;
        // No key: these tests cover the registration, and a render must not call MONEI.
        MONEISetup.ClearAPIKey();
        // Set directly: these tests cover the registration, not the checks of Enabled.
        MONEISetup.Enabled := true;
        MONEISetup."Always Include on Documents" := true;
        MONEISetup.Modify();

        if not IsInitialized then begin
            CompanyInformation.Get();
            CompanyInformation."Allow Blank Payment Info." := true;
            CompanyInformation.Modify();
            LibraryERMCountryData.CreateVATData();
            LibraryERMCountryData.UpdateGeneralLedgerSetup();
            LibraryERMCountryData.UpdateGeneralPostingSetup();
            LibraryERMCountryData.UpdateSalesReceivablesSetup();
            IsInitialized := true;
        end;

        Commit();
    end;

    local procedure CreateSalesInvoice(var SalesHeader: Record "Sales Header")
    var
        PaymentMethod: Record "Payment Method";
        SalesLine: Record "Sales Line";
    begin
        LibrarySales.CreateSalesDocumentWithItem(SalesHeader, SalesLine, SalesHeader."Document Type"::Invoice, '', '', 1, '', 0D);
        // ES posting requires a payment method, and one with a balancing account blocks payment services.
        if not PaymentMethod.Get('MONEITEST') then begin
            PaymentMethod.Init();
            PaymentMethod.Code := 'MONEITEST';
            PaymentMethod.Insert();
        end;
        SalesHeader."Payment Method Code" := PaymentMethod.Code;
        SalesHeader.Modify();
    end;

    local procedure CreatePostedSalesInvoice(var SalesInvoiceHeader: Record "Sales Invoice Header")
    var
        SalesHeader: Record "Sales Header";
    begin
        CreateSalesInvoice(SalesHeader);
        SalesHeader.SetDefaultPaymentServices();
        SalesHeader.Modify(true);
        SalesInvoiceHeader.Get(LibrarySales.PostSalesDocument(SalesHeader, true, true));
    end;

    local procedure SaveInvoiceAsPdf(var SalesInvoiceHeader: Record "Sales Invoice Header")
    var
        TempBlob: Codeunit "Temp Blob";
        InvoiceRecordRef: RecordRef;
        PdfOutStream: OutStream;
    begin
        TempBlob.CreateOutStream(PdfOutStream);
        SalesInvoiceHeader.SetRecFilter();
        InvoiceRecordRef.GetTable(SalesInvoiceHeader);
        Report.SaveAs(Report::"Standard Sales - Invoice", '', ReportFormat::Pdf, PdfOutStream, InvoiceRecordRef);
    end;

    local procedure SaveSetOf(SetRecordId: RecordId): Integer
    var
        TempRecordSetBuffer: Record "Record Set Buffer" temporary;
        RecordSetManagement: Codeunit "Record Set Management";
    begin
        TempRecordSetBuffer.No := 1;
        TempRecordSetBuffer."Value RecordID" := SetRecordId;
        TempRecordSetBuffer.Insert();
        exit(RecordSetManagement.SaveSet(TempRecordSetBuffer));
    end;

    local procedure SetHoldsMONEI(SetID: Integer): Boolean
    var
        MONEISetup: Record "MONEI Setup";
        TempRecordSetBuffer: Record "Record Set Buffer" temporary;
        RecordSetManagement: Codeunit "Record Set Management";
    begin
        MONEISetup.Get();
        RecordSetManagement.GetSet(TempRecordSetBuffer, SetID);
        TempRecordSetBuffer.SetRange("Value RecordID", MONEISetup.RecordId());
        exit(not TempRecordSetBuffer.IsEmpty());
    end;

    local procedure ListHoldsMONEI(SelectedPaymentServices: Text): Boolean
    begin
        exit(StrPos(',' + SelectedPaymentServices + ',', ',' + ServiceNameTok + ',') > 0);
    end;

    [ConfirmHandler]
    procedure ConfirmYesHandler(Question: Text[1024]; var Reply: Boolean)
    begin
        Reply := true;
    end;
}
