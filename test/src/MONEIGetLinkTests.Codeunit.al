namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Finance.Currency;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Foundation.Company;
using Microsoft.Sales.Document;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using MONEI.Payments;
using System.Globalization;
using System.TestLibraries.Utilities;

codeunit 70500902 "MONEI GetLink Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;
    TestHttpRequestPolicy = BlockOutboundRequests;
    Permissions = tabledata "Cust. Ledger Entry" = m;

    var
        Assert: Codeunit "Library Assert";
        LibrarySales: Codeunit "Library - Sales";
        LibraryERM: Codeunit "Library - ERM";
        LibraryERMCountryData: Codeunit "Library - ERM Country Data";
        LibraryLowerPermissions: Codeunit "Library - Lower Permissions";
        LibraryReportDataset: Codeunit "Library - Report Dataset";
        MONEIHttpMock: Codeunit "MONEI Http Mock";
        MONEITestLibrary: Codeunit "MONEI Test Library";
        MONEIPayments: Codeunit "MONEI Payments";
        IsInitialized: Boolean;
        NotificationCount: Integer;
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;
        LiveKeyTok: Label 'pk_live_0123456789abcdef0123456789abcdef', Locked = true;
        FirstPaymentIdTok: Label '1111111111111111111111111111111111111111', Locked = true;
        SecondPaymentIdTok: Label '2222222222222222222222222222222222222222', Locked = true;
        LinkTok: Label 'https://secure.monei.com/payments/%1', Locked = true;
        CreateRouteTok: Label '/payments', Locked = true;
        PaymentRouteTok: Label '/payments/%1', Locked = true;
        CancelRouteTok: Label '/payments/%1/cancel', Locked = true;
        FixtureOrderIdTok: Label 'FIX-order', Locked = true;
        OrderIdCharsTok: Label 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@./#&+-', Locked = true;
        LinkColumnTok: Label 'PaymentServiceLogo_Url', Locked = true;
        LinkCaptionColumnTok: Label 'PaymentServiceLogo_UrlText', Locked = true;
        SpanishLinkCaptionTok: Label 'Pagar con MONEI', Locked = true;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure RenderedInvoicePrintsCreatedLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: the link is missing on the PDF.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        EnqueueCreate(FirstPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, FirstPaymentIdTok), RenderInvoice(SalesInvoiceHeader), 'The invoice must print the created MONEI link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(SalesInvoiceHeader."No.", MONEIPayment."Invoice No.", 'The row must belong to the invoice.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure SpanishInvoicePrintsSpanishLinkCaption()
    var
        Language: Record Language;
        SalesHeader: Record "Sales Header";
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: the es-ES translation is not in the app, or its ids do not match, so a Spanish invoice prints the link text in English.
        Initialize();
        Language.SetRange("Windows Language ID", 3082);
        Language.FindFirst();
        CreateSalesInvoice(SalesHeader, '');
        SalesHeader."Language Code" := Language.Code;
        SalesHeader.Modify();
        PostSalesInvoice(SalesHeader, SalesInvoiceHeader);
        EnqueueCreate(FirstPaymentIdTok);

        SalesInvoiceHeader.SetRecFilter();
        LibraryReportDataset.RunReportAndLoad(Report::"Standard Sales - Invoice", SalesInvoiceHeader, '');

        Assert.AreEqual(SpanishLinkCaptionTok, GetPrintedValue(LinkCaptionColumnTok), 'A Spanish invoice must print the link text in Spanish.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure SecondRenderReusesLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        FirstLink: Text;
    begin
        // Bug: duplicate payable links. Email renders an invoice twice and Post and Send three times.
        Initialize();
        FirstLink := CreateFirstLink(SalesInvoiceHeader);

        Assert.AreEqual(FirstLink, MONEIPayments.GetLink(SalesInvoiceHeader), 'A second render must print the same link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 0);
        MONEIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        Assert.AreEqual(1, MONEIPayment.Count(), 'A second render must not add a row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PartPaymentRenewsLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: two payable links, the old one for the full amount.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, Round(SalesInvoiceHeader.GetRemainingAmount() / 2, 0.01));
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');
        EnqueueCancelled(FirstPaymentIdTok);
        EnqueueCreate(SecondPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), MONEIPayments.GetLink(SalesInvoiceHeader), 'A changed remaining amount must print a new link.');

        AssertRequests(FirstPaymentIdTok, 1, 1, 1);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(MONEIPayment.Status::Canceled, MONEIPayment.Status, 'The old row must be closed as Canceled.');
        FindRow(SecondPaymentIdTok, MONEIPayment);
        Assert.AreEqual(SalesInvoiceHeader.GetRemainingAmount(), MONEIPayment.Amount, 'The new link must be for the remaining amount.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PendingProcessingKeepsOldLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        FirstLink: Text;
    begin
        // Bug: a double payment while the buyer is paying.
        Initialize();
        FirstLink := CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-pending-processing', 'PENDING_PROCESSING');

        Assert.AreEqual(FirstLink, MONEIPayments.GetLink(SalesInvoiceHeader), 'A payment in flight must keep its link.');

        AssertRequests(FirstPaymentIdTok, 1, 0, 0);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure FailedOldPaymentGetsNewLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a dead link is printed forever.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-failed', 'FAILED');
        EnqueueCreate(SecondPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), MONEIPayments.GetLink(SalesInvoiceHeader), 'A failed payment must get a new link.');

        AssertRequests(FirstPaymentIdTok, 1, 0, 1);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(MONEIPayment.Status::Failed, MONEIPayment.Status, 'The old row must be closed as Failed.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure CancelConflictStillPendingKeepsOldLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        FirstLink: Text;
    begin
        // Bug: two payable links after a lost cancel race.
        Initialize();
        FirstLink := CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');
        MONEIHttpMock.Enqueue(HttpRequestType::POST, StrSubstNo(CancelRouteTok, FirstPaymentIdTok), 'cancel-409');
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');

        Assert.AreEqual(FirstLink, MONEIPayments.GetLink(SalesInvoiceHeader), 'A payment that is still pending after a failed cancel must keep its link.');

        AssertRequests(FirstPaymentIdTok, 2, 1, 0);
    end;

    [Test]
    [HandlerFunctions('HttpHandler,NotificationHandler')]
    procedure CancelConflictAfterPartPaymentPrintsNoLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: after a part payment, a refused cancel prints the old link, and the buyer pays the old, higher amount.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, Round(SalesInvoiceHeader.GetRemainingAmount() / 2, 0.01));
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');
        MONEIHttpMock.Enqueue(HttpRequestType::POST, StrSubstNo(CancelRouteTok, FirstPaymentIdTok), 'cancel-409');
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'An old link for another amount must not be printed.');

        AssertRequests(FirstPaymentIdTok, 2, 1, 0);
        Assert.AreEqual(1, NotificationCount, 'The user must be told why the invoice has no link.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure CancelRefusedBecausePaidPrintsNoLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: a second payable link on a paid invoice.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');
        MONEIHttpMock.Enqueue(HttpRequestType::POST, StrSubstNo(CancelRouteTok, FirstPaymentIdTok), 'cancel-400');
        EnqueueGet(FirstPaymentIdTok, 'get-succeeded', 'SUCCEEDED');

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'A payment paid during the cancel must print no link.');

        AssertRequests(FirstPaymentIdTok, 2, 1, 0);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PaidOldPaymentPrintsNoLinkAndIsCheckedNow()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a double payment after a reprint, when the buyer paid and Sync did not run yet.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, Round(SalesInvoiceHeader.GetRemainingAmount() / 2, 0.01));
        EnqueueGet(FirstPaymentIdTok, 'get-succeeded', 'SUCCEEDED');

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'A paid payment must print no link.');

        AssertRequests(FirstPaymentIdTok, 1, 0, 0);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(MONEIPayment.Status::Succeeded, MONEIPayment.Status, 'The row must show the paid status.');
        MONEITestLibrary.AssertNearNowInDays(MONEIPayment."Next Check At", 0, 'Next Check At must be now, so Sync posts the receipt at once.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure LinkExpiringWithinOneDayIsRenewed()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: the buyer opens a dead link.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');
        EnqueueCancelled(FirstPaymentIdTok);
        EnqueueCreate(SecondPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), MONEIPayments.GetLink(SalesInvoiceHeader), 'A link that expires within a day must be renewed.');

        AssertRequests(FirstPaymentIdTok, 1, 1, 1);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ExpiryIsDueDatePlusGraceDays()
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: the grace days are ignored.
        Initialize();

        CreateLinkDueOn(Today() + 20, MONEIPayment);

        MONEITestLibrary.AssertNearNowInDays(MONEIPayment."Expires At", 50, 'A link due in 20 days must expire 30 grace days after the due date.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure OverdueInvoiceLinkExpiresInSevenDays()
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: MONEI refuses an expiry in the past with a 400, so an overdue invoice never gets a link.
        Initialize();

        CreateLinkDueOn(Today() - 40, MONEIPayment);

        MONEITestLibrary.AssertNearNowInDays(MONEIPayment."Expires At", 7, 'A link whose due date plus grace days is past must expire in 7 days.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure FarDueDateLinkExpiresInNinetyDays()
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: MONEI deletes payments after 6 months, so the row would point to nothing.
        Initialize();

        CreateLinkDueOn(Today() + 200, MONEIPayment);

        MONEITestLibrary.AssertNearNowInDays(MONEIPayment."Expires At", 90, 'A link must expire in 90 days at most.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure InvoiceNoWithSpaceGetsValidOrderId()
    var
        SalesHeader: Record "Sales Header";
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        Suffix: Text;
        Index: Integer;
    begin
        // Bug: MONEI refuses the create with a 400 on an orderId outside ^[a-zA-Z0-9_@./#&+-]{1,40}$.
        Initialize();
        CreateSalesInvoice(SalesHeader, '');
        Suffix := CopyStr(DelChr(Format(CreateGuid()), '=', '{}-'), 1, 10);
        SalesHeader."Posting No." := CopyStr('M ' + Suffix, 1, MaxStrLen(SalesHeader."Posting No."));
        SalesHeader.Modify();
        PostSalesInvoice(SalesHeader, SalesInvoiceHeader);
        EnqueueCreate(FirstPaymentIdTok);

        MONEIPayments.GetLink(SalesInvoiceHeader);

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.IsTrue(MONEIPayment."Order Id".StartsWith('M-' + Suffix + '-'), StrSubstNo('The space must become a hyphen. Order Id: %1', MONEIPayment."Order Id"));
        for Index := 1 to StrLen(MONEIPayment."Order Id") do
            Assert.IsTrue(StrPos(OrderIdCharsTok, CopyStr(MONEIPayment."Order Id", Index, 1)) > 0, StrSubstNo('Order Id %1 has a character that MONEI refuses.', MONEIPayment."Order Id"));
    end;

    [Test]
    [HandlerFunctions('HttpHandler,NotificationHandler')]
    procedure USDInvoiceGetsNoLink()
    var
        Currency: Record Currency;
        SalesHeader: Record "Sales Header";
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: links that cannot be paid, because MONEI links are EUR only.
        Initialize();
        Currency.Get(LibraryERM.CreateCurrencyWithRandomExchRates());
        Currency."ISO Code" := 'USD';
        Currency.Modify();
        CreateSalesInvoice(SalesHeader, Currency.Code);
        PostSalesInvoice(SalesHeader, SalesInvoiceHeader);
        // BaseApp sends its own notification while it creates and posts a foreign-currency invoice.
        NotificationCount := 0;

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'A USD invoice must get no link.');

        Assert.AreEqual(1, NotificationCount, 'The user must be told why the invoice has no link.');
        AssertNoMONEIRequest();
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure InvoiceSentToCarteraGetsNoLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        CustLedgerEntry: Record "Cust. Ledger Entry";
    begin
        // Bug: the buyer pays a bill that the bank also collects.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        CustLedgerEntry.SetRange("Document Type", CustLedgerEntry."Document Type"::Invoice);
        CustLedgerEntry.SetRange("Document No.", SalesInvoiceHeader."No.");
        CustLedgerEntry.FindFirst();
        CustLedgerEntry."Document Situation" := CustLedgerEntry."Document Situation"::Cartera;
        CustLedgerEntry.Modify();

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'An invoice sent to Cartera must get no link.');

        AssertNoMONEIRequest();
    end;

    [Test]
    [HandlerFunctions('HttpHandler,NotificationHandler')]
    procedure FullyPaidInvoiceReprintIsSilent()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        ControlNotification: Notification;
    begin
        // Bug: noise on every reprint of a paid invoice.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, SalesInvoiceHeader.GetRemainingAmount());

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'A paid invoice must get no link.');

        Assert.AreEqual(0, NotificationCount, 'A paid invoice must not send a notification.');
        AssertNoMONEIRequest();
        // The listed handler must run once, so the count above is measured by a live handler.
        ControlNotification.Message('control');
        ControlNotification.Send();
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ReprintAfterFailedRowGetsNewLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: no way to resend the invoice after a decline.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetRowStatus(FirstPaymentIdTok, "MONEI Payment Status"::Failed);
        EnqueueCreate(SecondPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), MONEIPayments.GetLink(SalesInvoiceHeader), 'A reprint after a failed payment must print a new link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ReprintAfterNotFoundRowGetsNewLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: an invoice is blocked for good after the API key changes to another account.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetRowStatus(FirstPaymentIdTok, "MONEI Payment Status"::"Not Found");
        EnqueueCreate(SecondPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), MONEIPayments.GetLink(SalesInvoiceHeader), 'A reprint after a Not Found row must print a new link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure SucceededRowInReviewPrintsNoLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a double payment after a receipt failed to post.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        MONEIPayment.Status := MONEIPayment.Status::Succeeded;
        MONEIPayment."Needs Review" := true;
        MONEIPayment.Modify();

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'A paid row in review must print no link.');

        AssertNoMONEIRequest();
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure TestModeRowIgnoredWithLiveKey()
    var
        MONEISetup: Record "MONEI Setup";
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        LiveLink: Text;
    begin
        // Bug: a test-mode link is printed on a live invoice, or a live link is not reused and every render makes a new payable link.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        MONEISetup.Get();
        MONEISetup.SetAPIKey(LiveKeyTok);
        MONEIHttpMock.EnqueueLivePayment(HttpRequestType::POST, CreateRouteTok, 'create', SecondPaymentIdTok, FixtureOrderIdTok, 110, 'PENDING');

        LiveLink := MONEIPayments.GetLink(SalesInvoiceHeader);
        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), LiveLink, 'A live key must not reuse a test-mode link.');
        Assert.AreEqual(LiveLink, MONEIPayments.GetLink(SalesInvoiceHeader), 'A second render with the live key must reuse the live link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        MONEIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        MONEIPayment.SetRange("Live Mode", true);
        Assert.AreEqual(1, MONEIPayment.Count(), 'The live key must store exactly one live row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure RenewOfUnknownPaymentFlagsRowAndCreatesLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: after a key change to another account, the old payment is unknown to MONEI and the invoice never gets a new link.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        MONEIHttpMock.Enqueue(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, FirstPaymentIdTok), 'get-404');
        EnqueueCreate(SecondPaymentIdTok);

        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), MONEIPayments.GetLink(SalesInvoiceHeader), 'An unknown old payment must get a new link.');

        AssertRequests(FirstPaymentIdTok, 1, 0, 1);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(MONEIPayment.Status::"Not Found", MONEIPayment.Status, 'The old row must be closed as Not Found.');
        Assert.IsTrue(MONEIPayment."Needs Review", 'The merchant must check a payment that MONEI does not know.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler,NotificationHandler')]
    procedure MalformedCreateAnswerStillRenders()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: printing aborts on a malformed MONEI answer.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        MONEIHttpMock.Enqueue(HttpRequestType::POST, CreateRouteTok, 'create-no-redirect');

        Assert.AreEqual('', RenderInvoice(SalesInvoiceHeader), 'An answer without a link must print no link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        MONEIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        Assert.IsTrue(MONEIPayment.IsEmpty(), 'An answer without a link must store no row.');
        Assert.AreEqual(1, NotificationCount, 'The user must be told why the invoice has no link.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler,NotificationHandler')]
    procedure AmountAboveMaximumGetsNoLink()
    var
        SalesHeader: Record "Sales Header";
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        // Bug: MONEI refuses the create with a 400 on every print.
        Initialize();
        CreateSalesInvoice(SalesHeader, '');
        SetUnitPrice(SalesHeader, 150000);
        PostSalesInvoice(SalesHeader, SalesInvoiceHeader);

        Assert.AreEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'An invoice above EUR 100,000 must get no link.');

        Assert.AreEqual(1, NotificationCount, 'The user must be told why the invoice has no link.');
        AssertNoMONEIRequest();
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure DraftInvoiceGetsNoLink()
    var
        SalesHeader: Record "Sales Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: payments are made for drafts that may never be posted.
        Initialize();
        CreateSalesInvoice(SalesHeader, '');
        SalesHeader.SetDefaultPaymentServices();
        SalesHeader.Modify(true);
        SalesHeader.SetRecFilter();

        LibraryReportDataset.RunReportAndLoad(Report::"Standard Sales - Draft Invoice", SalesHeader, '');

        Assert.AreEqual('', GetPrintedValue(LinkColumnTok), 'A draft invoice must print no link.');
        MONEIPayment.SetRange("Invoice No.", SalesHeader."No.");
        Assert.IsTrue(MONEIPayment.IsEmpty(), 'A draft invoice must store no row.');
        AssertNoMONEIRequest();
    end;

    [Test]
    [HandlerFunctions('HttpHandler,NotificationHandler')]
    procedure MONEIDownStillRenders()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: invoices cannot print while MONEI is down.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        MONEIHttpMock.Enqueue(HttpRequestType::POST, CreateRouteTok, 'create-500');

        Assert.AreEqual('', RenderInvoice(SalesInvoiceHeader), 'A MONEI error must print no link.');

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        MONEIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        Assert.IsTrue(MONEIPayment.IsEmpty(), 'A MONEI error must store no row.');
        Assert.AreEqual(1, NotificationCount, 'The user must be told why the invoice has no link.');
    end;

    // The lowered-permission tests come last: they change the permissions of the session.
    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ClerkCreatesLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        ControlPayment: Record "MONEI Payment";
        Link: Text;
        ModifyError: Text;
        IsMockStartedHere: Boolean;
    begin
        // Bug: the method-level inherent permission misses a write, so printing aborts for clerks without MONEI User.
        Initialize();
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        ControlPayment.Init();
        ControlPayment."Invoice No." := 'CONTROL';
        ControlPayment.Insert(true);
        EnqueueCreate(FirstPaymentIdTok);
        Commit();

        StartClerkPermissions(IsMockStartedHere);
        Link := MONEIPayments.GetLink(SalesInvoiceHeader);
        Commit();
        // Negative control: the lowered set has no write on MONEI Payment outside GetLink.
        ControlPayment."Review Reason" := 'changed';
        asserterror ControlPayment.Modify();
        ModifyError := GetLastErrorText();
        StopClerkPermissions(IsMockStartedHere);

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        Assert.IsTrue(StrPos(ModifyError, 'MONEI Payment') > 0, StrSubstNo('A clerk must not modify MONEI Payment directly. Error: %1', ModifyError));
        Assert.AreEqual(StrSubstNo(LinkTok, FirstPaymentIdTok), Link, 'A clerk must get the link.');
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(SalesInvoiceHeader."No.", MONEIPayment."Invoice No.", 'The row must be inserted for a clerk.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ClerkRenewsLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        Link: Text;
        IsMockStartedHere: Boolean;
    begin
        // Bug: the renew path writes outside the inherent permission, so a reprint aborts for clerks.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-pending', 'PENDING');
        EnqueueCancelled(FirstPaymentIdTok);
        EnqueueCreate(SecondPaymentIdTok);
        Commit();

        StartClerkPermissions(IsMockStartedHere);
        Link := MONEIPayments.GetLink(SalesInvoiceHeader);
        Commit();
        StopClerkPermissions(IsMockStartedHere);

        AssertRequests(FirstPaymentIdTok, 1, 1, 1);
        Assert.AreEqual(StrSubstNo(LinkTok, SecondPaymentIdTok), Link, 'A clerk must get the renewed link.');
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(MONEIPayment.Status::Canceled, MONEIPayment.Status, 'The old row must be closed for a clerk.');
        FindRow(SecondPaymentIdTok, MONEIPayment);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ClerkReprintsPaidLink()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        IsMockStartedHere: Boolean;
    begin
        // Bug: the paid-like path writes outside the inherent permission, so a reprint aborts for clerks.
        Initialize();
        CreateFirstLink(SalesInvoiceHeader);
        SetExpiringSoon(FirstPaymentIdTok);
        EnqueueGet(FirstPaymentIdTok, 'get-succeeded', 'SUCCEEDED');
        Commit();

        StartClerkPermissions(IsMockStartedHere);
        MONEIPayments.GetLink(SalesInvoiceHeader);
        Commit();
        StopClerkPermissions(IsMockStartedHere);

        AssertRequests(FirstPaymentIdTok, 1, 0, 0);
        FindRow(FirstPaymentIdTok, MONEIPayment);
        Assert.AreEqual(MONEIPayment.Status::Succeeded, MONEIPayment.Status, 'The row must show the paid status for a clerk.');
        MONEITestLibrary.AssertNearNowInDays(MONEIPayment."Next Check At", 0, 'Next Check At must be set for a clerk.');
    end;

    local procedure Initialize()
    var
        MONEISetup: Record "MONEI Setup";
        CompanyInformation: Record "Company Information";
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        MONEIHttpMock.Reset();
        NotificationCount := 0;

        if not MONEISetup.Get() then begin
            MONEISetup.Init();
            MONEISetup.Insert();
        end;
        MONEISetup.SetAPIKey(TestKeyTok);
        // Set directly: these tests cover the links, not the checks of Enabled.
        MONEISetup.Enabled := true;
        MONEISetup."Always Include on Documents" := true;
        MONEISetup."Link Grace Days" := 30;
        MONEISetup.Modify();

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
            IsInitialized := true;
        end;

        Commit();
    end;

    local procedure CreateSalesInvoice(var SalesHeader: Record "Sales Header"; CurrencyCode: Code[10])
    var
        PaymentMethod: Record "Payment Method";
        SalesLine: Record "Sales Line";
    begin
        LibrarySales.CreateFCYSalesDocumentWithItem(SalesHeader, SalesLine, SalesHeader."Document Type"::Invoice, '', '', 1, '', 0D, CurrencyCode);
        // ES posting requires a payment method, and one with a balancing account blocks payment services.
        if not PaymentMethod.Get('MONEITEST') then begin
            PaymentMethod.Init();
            PaymentMethod.Code := 'MONEITEST';
            PaymentMethod.Insert();
        end;
        SalesHeader."Payment Method Code" := PaymentMethod.Code;
        SalesHeader.Modify();
    end;

    local procedure PostSalesInvoice(var SalesHeader: Record "Sales Header"; var SalesInvoiceHeader: Record "Sales Invoice Header")
    begin
        SalesHeader.SetDefaultPaymentServices();
        SalesHeader.Modify(true);
        SalesInvoiceHeader.Get(LibrarySales.PostSalesDocument(SalesHeader, true, true));
    end;

    local procedure CreatePostedSalesInvoice(var SalesInvoiceHeader: Record "Sales Invoice Header")
    var
        SalesHeader: Record "Sales Header";
    begin
        CreateSalesInvoice(SalesHeader, '');
        PostSalesInvoice(SalesHeader, SalesInvoiceHeader);
    end;

    local procedure CreateFirstLink(var SalesInvoiceHeader: Record "Sales Invoice Header") Link: Text
    begin
        CreatePostedSalesInvoice(SalesInvoiceHeader);
        EnqueueCreate(FirstPaymentIdTok);
        Link := MONEIPayments.GetLink(SalesInvoiceHeader);
        Assert.AreEqual(StrSubstNo(LinkTok, FirstPaymentIdTok), Link, 'Precondition: the first render must create the link.');
        MONEIHttpMock.Reset();
    end;

    local procedure CreateLinkDueOn(DueDate: Date; var MONEIPayment: Record "MONEI Payment")
    var
        SalesHeader: Record "Sales Header";
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        CreateSalesInvoice(SalesHeader, '');
        SalesHeader."Due Date" := DueDate;
        SalesHeader.Modify();
        PostSalesInvoice(SalesHeader, SalesInvoiceHeader);
        EnqueueCreate(FirstPaymentIdTok);

        MONEIPayments.GetLink(SalesInvoiceHeader);

        AssertRequests(FirstPaymentIdTok, 0, 0, 1);
        FindRow(FirstPaymentIdTok, MONEIPayment);
    end;

    local procedure SetUnitPrice(SalesHeader: Record "Sales Header"; UnitPrice: Decimal)
    var
        SalesLine: Record "Sales Line";
    begin
        SalesLine.SetRange("Document Type", SalesHeader."Document Type");
        SalesLine.SetRange("Document No.", SalesHeader."No.");
        SalesLine.FindFirst();
        SalesLine.Validate("Unit Price", UnitPrice);
        SalesLine.Modify(true);
    end;

    local procedure SetExpiringSoon(PaymentId: Text)
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        FindRow(PaymentId, MONEIPayment);
        MONEIPayment."Expires At" := CurrentDateTime() + 3600000;
        MONEIPayment.Modify();
    end;

    // Stands in for Sync, which closes rows from Task 6 on.
    local procedure SetRowStatus(PaymentId: Text; NewStatus: Enum "MONEI Payment Status")
    var
        MONEIPayment: Record "MONEI Payment";
    begin
        FindRow(PaymentId, MONEIPayment);
        MONEIPayment.Status := NewStatus;
        MONEIPayment.Modify();
    end;

    local procedure FindRow(PaymentId: Text; var MONEIPayment: Record "MONEI Payment")
    begin
        MONEIPayment.Reset();
        MONEIPayment.SetRange("Payment Id", PaymentId);
        Assert.IsTrue(MONEIPayment.FindLast(), StrSubstNo('No MONEI Payment row for payment %1.', PaymentId));
    end;

    local procedure EnqueueCreate(PaymentId: Text)
    begin
        MONEIHttpMock.EnqueuePayment(HttpRequestType::POST, CreateRouteTok, 'create', PaymentId, FixtureOrderIdTok, 110, 'PENDING');
    end;

    local procedure EnqueueGet(PaymentId: Text; FixtureName: Text; Status: Text)
    begin
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentId), FixtureName, PaymentId, FixtureOrderIdTok, 110, Status);
    end;

    local procedure EnqueueCancelled(PaymentId: Text)
    begin
        MONEIHttpMock.EnqueuePayment(HttpRequestType::POST, StrSubstNo(CancelRouteTok, PaymentId), 'cancel-200', PaymentId, FixtureOrderIdTok, 110, 'CANCELED');
    end;

    local procedure AssertRequests(PaymentId: Text; Gets: Integer; Cancels: Integer; Creates: Integer)
    begin
        Assert.AreEqual(Gets, MONEIHttpMock.RequestCount(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentId)), 'GET requests for the old payment.');
        Assert.AreEqual(Cancels, MONEIHttpMock.RequestCount(HttpRequestType::POST, StrSubstNo(CancelRouteTok, PaymentId)), 'Cancel requests for the old payment.');
        Assert.AreEqual(Creates, MONEIHttpMock.RequestCount(HttpRequestType::POST, CreateRouteTok), 'Create requests.');
        Assert.AreEqual(0, MONEIHttpMock.UnmatchedCount(), 'Requests with no queued answer.');
    end;

    local procedure AssertNoMONEIRequest()
    var
        MONEIAPIClient: Codeunit "MONEI API Client";
        Response: JsonObject;
    begin
        // Nothing is queued, so any request would count as unmatched.
        Assert.AreEqual(0, MONEIHttpMock.UnmatchedCount(), 'No request to MONEI was expected.');
        // The listed handler must run once, so the count above is measured by a live handler.
        MONEIAPIClient.GetPayment('control', Response);
    end;

    local procedure RenderInvoice(SalesInvoiceHeader: Record "Sales Invoice Header"): Text
    begin
        SalesInvoiceHeader.SetRecFilter();
        LibraryReportDataset.RunReportAndLoad(Report::"Standard Sales - Invoice", SalesInvoiceHeader, '');
        exit(GetPrintedValue(LinkColumnTok));
    end;

    local procedure GetPrintedValue(ColumnName: Text): Text
    var
        Value: Variant;
        PrintedValue: Text;
    begin
        while LibraryReportDataset.GetNextRow() do
            if LibraryReportDataset.CurrentRowHasElement(ColumnName) then begin
                LibraryReportDataset.FindCurrentRowValue(ColumnName, Value);
                PrintedValue := Format(Value);
                if PrintedValue <> '' then
                    exit(PrintedValue);
            end;
        exit('');
    end;

    local procedure StartClerkPermissions(var IsMockStartedHere: Boolean)
    begin
        IsMockStartedHere := not LibraryLowerPermissions.CanLowerPermission();
        if IsMockStartedHere then
            LibraryLowerPermissions.StartLoggingNAVPermissions();
        LibraryLowerPermissions.SetSalesDocsPost();
    end;

    local procedure StopClerkPermissions(IsMockStartedHere: Boolean)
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

    [SendNotificationHandler]
    procedure NotificationHandler(var SentNotification: Notification): Boolean
    begin
        NotificationCount += 1;
    end;
}
