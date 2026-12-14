namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Foundation.Company;
using Microsoft.Sales.Document;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using MONEI.Payments;
using System.TestLibraries.Utilities;

codeunit 70500905 "MONEI Permission Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;
    TestHttpRequestPolicy = BlockOutboundRequests;

    var
        Assert: Codeunit "Library Assert";
        LibrarySales: Codeunit "Library - Sales";
        LibraryERM: Codeunit "Library - ERM";
        LibraryERMCountryData: Codeunit "Library - ERM Country Data";
        LibraryLowerPermissions: Codeunit "Library - Lower Permissions";
        MONEIHttpMock: Codeunit "MONEI Http Mock";
        MONEITestLibrary: Codeunit "MONEI Test Library";
        MONEIPayments: Codeunit "MONEI Payments";
        IsInitialized: Boolean;
        ClearingBankAccountNo: Code[20];
        PaymentNos: Code[20];
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;
        PaymentIdTok: Label '5555555555555555555555555555555555555555', Locked = true;
        LinkTok: Label 'https://secure.monei.com/payments/%1', Locked = true;
        CreateRouteTok: Label '/payments', Locked = true;
        PaymentRouteTok: Label '/payments/%1', Locked = true;
        FixtureOrderIdTok: Label 'FIX-order', Locked = true;
        MONEIUserTok: Label 'MONEI USER', Locked = true;
        EDocCoreReadTok: Label 'E-DOC. CORE - READ', Locked = true;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure MONEIUserGetsLinkAndPostsReceipt()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEISetup: Record "MONEI Setup";
        MONEIPayment: Record "MONEI Payment";
        CustLedgerEntry: Record "Cust. Ledger Entry";
        Link: Text;
        ModifyError: Text;
        IsMockStartedHere: Boolean;
    begin
        // Bug: the app needs SUPER, which AppSource rejects: a user with MONEI User and the standard sales and posting sets cannot make a link or post a receipt.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        MONEIHttpMock.EnqueuePayment(HttpRequestType::POST, CreateRouteTok, 'create', PaymentIdTok, FixtureOrderIdTok, 110, 'PENDING');
        Commit();

        StartMONEIUserPermissions(IsMockStartedHere);
        Link := MONEIPayments.GetLink(SalesInvoiceHeader);
        Commit();
        MONEIPayment.SetRange("Payment Id", PaymentIdTok);
        MONEIPayment.FindFirst();
        EnqueueGet(MONEIPayment);
        EnqueueGet(MONEIPayment);
        MONEIPayments.Sync(MONEIPayment);
        // Negative control: the lowered set is in force, and MONEI User only reads the setup.
        MONEISetup.Get();
        MONEISetup."Link Grace Days" += 1;
        asserterror MONEISetup.Modify();
        ModifyError := GetLastErrorText();
        StopMONEIUserPermissions(IsMockStartedHere);

        Assert.IsTrue(StrPos(ModifyError, MONEISetup.TableCaption()) > 0, StrSubstNo('MONEI User must not modify MONEI Setup. Error: %1', ModifyError));
        Assert.AreEqual(StrSubstNo(LinkTok, PaymentIdTok), Link, 'MONEI User must get the link.');
        Assert.AreEqual(1, MONEIHttpMock.RequestCount(HttpRequestType::POST, CreateRouteTok), 'Create requests.');
        Assert.AreEqual(2, MONEIHttpMock.RequestCount(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok)), 'GET requests for the payment.');
        MONEIPayment.Get(MONEIPayment."Entry No.");
        Assert.IsTrue(MONEIPayment."Receipt Posted",
            StrSubstNo('MONEI User must post the receipt. Last Error: %1. Review Reason: %2', MONEIPayment."Last Error", MONEIPayment."Review Reason"));
        Assert.IsFalse(MONEIPayment."Needs Review", StrSubstNo('A posted receipt needs no review. Review Reason: %1', MONEIPayment."Review Reason"));
        Assert.AreEqual('', MONEIPayment."Last Error", 'Sync must end without an error.');
        CustLedgerEntry.SetRange("Customer No.", SalesInvoiceHeader."Bill-to Customer No.");
        CustLedgerEntry.SetRange("Document Type", CustLedgerEntry."Document Type"::Invoice);
        CustLedgerEntry.SetRange("Document No.", SalesInvoiceHeader."No.");
        CustLedgerEntry.FindFirst();
        Assert.IsFalse(CustLedgerEntry.Open, 'The receipt must close the invoice.');
    end;

    local procedure Initialize()
    var
        MONEISetup: Record "MONEI Setup";
        CompanyInformation: Record "Company Information";
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        MONEIHttpMock.Reset();

        if not IsInitialized then begin
            CompanyInformation.Get();
            CompanyInformation."Allow Blank Payment Info." := true;
            CompanyInformation.Modify();
            GeneralLedgerSetup.Get();
            GeneralLedgerSetup."LCY Code" := 'EUR';
            GeneralLedgerSetup.Modify();
            LibraryERMCountryData.CreateVATData();
            LibraryERMCountryData.UpdateGeneralLedgerSetup();
            LibraryERMCountryData.UpdateGeneralPostingSetup();
            LibraryERMCountryData.UpdateSalesReceivablesSetup();
            ClearingBankAccountNo := LibraryERM.CreateBankAccountNo();
            PaymentNos := LibraryERM.CreateNoSeriesCode();
            IsInitialized := true;
        end;
        // Receipts post on today's date, whatever the work date of the test database is.
        LibraryERM.SetAllowPostingFromTo(0D, 0D);

        if not MONEISetup.Get() then begin
            MONEISetup.Init();
            MONEISetup.Insert();
        end;
        MONEISetup.SetAPIKey(TestKeyTok);
        // Set directly: this test covers permissions, not the checks of Enabled.
        MONEISetup.Enabled := true;
        MONEISetup."Always Include on Documents" := true;
        MONEISetup."Link Grace Days" := 30;
        MONEISetup."Clearing Account Type" := MONEISetup."Clearing Account Type"::"Bank Account";
        MONEISetup."Clearing Account No." := ClearingBankAccountNo;
        MONEISetup."Payment Nos." := PaymentNos;
        MONEISetup.Modify();

        Commit();
    end;

    local procedure CreatePostedSalesInvoice(var SalesInvoiceHeader: Record "Sales Invoice Header")
    var
        PaymentMethod: Record "Payment Method";
        SalesHeader: Record "Sales Header";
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
        SalesHeader.SetDefaultPaymentServices();
        SalesHeader.Modify(true);
        SalesInvoiceHeader.Get(LibrarySales.PostSalesDocument(SalesHeader, true, true));
    end;

    local procedure EnqueueGet(MONEIPayment: Record "MONEI Payment")
    begin
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded',
            PaymentIdTok, MONEIPayment."Order Id", MONEITestLibrary.ToCents(MONEIPayment.Amount), 'SUCCEEDED');
    end;

    local procedure StartMONEIUserPermissions(var IsMockStartedHere: Boolean)
    begin
        IsMockStartedHere := not LibraryLowerPermissions.CanLowerPermission();
        if IsMockStartedHere then
            LibraryLowerPermissions.StartLoggingNAVPermissions();
        // SetSalesDocsPost clears the earlier sets, so it comes first.
        LibraryLowerPermissions.SetSalesDocsPost();
        LibraryLowerPermissions.AddJournalsPost();
        // E-Document Core reads its table when any journal posts; D365 READ and the full-access sets include this set.
        LibraryLowerPermissions.AddPermissionSet(EDocCoreReadTok);
        LibraryLowerPermissions.AddPermissionSet(MONEIUserTok);
    end;

    local procedure StopMONEIUserPermissions(IsMockStartedHere: Boolean)
    begin
        if IsMockStartedHere then
            LibraryLowerPermissions.StopLoggingNAVPermissions()
        else
            LibraryLowerPermissions.SetOutsideO365Scope();
    end;

    [HttpClientHandler]
    procedure HttpHandler(Request: TestHttpRequestMessage; var Response: TestHttpResponseMessage): Boolean
    begin
        exit(MONEIHttpMock.HandleRequest(Request, Response));
    end;
}
