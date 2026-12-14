namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Bank.Ledger;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Foundation.Company;
using Microsoft.Sales.Document;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using MONEI.Payments;
using System.TestLibraries.Utilities;

codeunit 70500903 "MONEI Sync Tests"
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
        LibraryInventory: Codeunit "Library - Inventory";
        MONEIHttpMock: Codeunit "MONEI Http Mock";
        MONEITestLibrary: Codeunit "MONEI Test Library";
        MONEIPayments: Codeunit "MONEI Payments";
        IsInitialized: Boolean;
        ClearingBankAccountNo: Code[20];
        PaymentNos: Code[20];
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;
        PaymentIdTok: Label '3333333333333333333333333333333333333333', Locked = true;
        CreateRouteTok: Label '/payments', Locked = true;
        PaymentRouteTok: Label '/payments/%1', Locked = true;
        CancelRouteTok: Label '/payments/%1/cancel', Locked = true;
        FixtureOrderIdTok: Label 'FIX-order', Locked = true;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure SucceededPostsAppliedReceipt()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        PaymentEntry: Record "Cust. Ledger Entry";
        BankAccountLedgerEntry: Record "Bank Account Ledger Entry";
    begin
        // Bug: a paid link is never booked, and the invoice stays open; or a wrong conversion to cents flags every paid link.
        Initialize();
        CreateLinkedInvoiceInclVAT(121, SalesInvoiceHeader, MONEIPayment);
        // EUR 121.00 is 12100 cents at MONEI.
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded', PaymentIdTok, MONEIPayment."Order Id", 12100, 'SUCCEEDED');
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded', PaymentIdTok, MONEIPayment."Order Id", 12100, 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'The row must record the posted receipt.');
        Assert.AreEqual(PaymentIdTok, MONEIPayment."Payment Id", 'The row must keep the full payment ID.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A fully applied receipt needs no review.');
        AssertInvoiceClosed(SalesInvoiceHeader);
        FindReceipt(MONEIPayment, PaymentEntry);
        Assert.AreEqual(0, PaymentEntry."Remaining Amount", 'The payment must be fully applied to the invoice.');
        Assert.AreEqual(-121, PaymentEntry.Amount, 'The payment must be for the paid amount.');
        Assert.AreEqual(Today(), PaymentEntry."Posting Date", 'The receipt is posted on the day of the sync.');
        Assert.AreEqual(CopyStr(PaymentIdTok, 1, 35), PaymentEntry."External Document No.", 'The receipt must name the MONEI payment.');
        Assert.AreEqual('MONEI ' + PaymentIdTok, PaymentEntry.Description, 'The receipt must hold the full MONEI payment ID.');
        BankAccountLedgerEntry.SetRange("Bank Account No.", ClearingBankAccountNo);
        BankAccountLedgerEntry.SetRange("Document No.", MONEIPayment."Posted Document No.");
        Assert.IsTrue(BankAccountLedgerEntry.FindFirst(), 'The balancing entry must go to the clearing bank account.');
        Assert.AreEqual(121, BankAccountLedgerEntry.Amount, 'The clearing bank account must receive the paid amount.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PaidOutPolledLatePostsReceipt()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a payment that MONEI already paid out is never booked.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-paid-out', 'PAID_OUT');
        EnqueueGet(MONEIPayment, 'get-paid-out', 'PAID_OUT');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'A paid-out payment must be booked.');
        AssertInvoiceClosed(SalesInvoiceHeader);
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure StaleRecordPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        StalePayment: Record "MONEI Payment";
        PaymentCount: Integer;
    begin
        // Bug: Sync trusts the caller's stale record of a posted row and reads MONEI for it again.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        StalePayment := MONEIPayment;
        MONEIPayment.Status := MONEIPayment.Status::Succeeded;
        MONEIPayment."Receipt Posted" := true;
        MONEIPayment.Modify();
        PaymentCount := CountPayments(MONEIPayment."Customer No.");

        SyncRow(StalePayment);

        AssertRequests(0, 0);
        Assert.AreEqual(PaymentCount, CountPayments(MONEIPayment."Customer No."), 'A row with a posted receipt must not post again.');
        CallHandlerOnce();
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure SecondPostOfSameRowPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        StalePayment: Record "MONEI Payment";
        MONEIPostReceipt: Codeunit "MONEI Post Receipt";
        Response: JsonObject;
        MONEIStatus: Enum "MONEI Payment Status";
        PostedDocumentNo: Code[20];
        PaymentCount: Integer;
    begin
        // Bug: a double receipt when the job and Check now post the same row, and the second one read the row before the first posted.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        SyncRow(MONEIPayment);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'Precondition: the first sync must post the receipt.');
        PostedDocumentNo := MONEIPayment."Posted Document No.";
        PaymentCount := CountPayments(MONEIPayment."Customer No.");
        // The copy that the second sync holds: paid, no receipt yet. Only the lock and the re-read under it stop the second post.
        StalePayment := MONEIPayment;
        StalePayment."Receipt Posted" := false;
        StalePayment."Posted Document No." := '';
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        MONEIStatus := MONEIPayments.FetchPayment(MONEIPayment."Payment Id", Response);
        MONEIPostReceipt.SetPayment(MONEIStatus, Response);
        Commit();

        Assert.IsTrue(MONEIPostReceipt.Run(StalePayment), StrSubstNo('The second post must end with no error. Error: %1', GetLastErrorText()));

        MONEIPayment.Get(MONEIPayment."Entry No.");
        Assert.AreEqual(PaymentCount, CountPayments(MONEIPayment."Customer No."), 'The receipt must be posted one time only.');
        Assert.AreEqual(PostedDocumentNo, MONEIPayment."Posted Document No.", 'The row must keep the first receipt.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'The row with its one receipt needs no review.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure AmountMismatchPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a wrong amount is booked.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded',
            PaymentIdTok, MONEIPayment."Order Id", MONEITestLibrary.ToCents(MONEIPayment.Amount) + 1, 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'A different amount');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure OrderIdMismatchPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: another payment is booked against this invoice.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded',
            PaymentIdTok, FixtureOrderIdTok, MONEITestLibrary.ToCents(MONEIPayment.Amount), 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'A different order ID');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure CurrencyMismatchPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a foreign-currency payment is booked as EUR.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        MONEIHttpMock.EnqueuePaymentInCurrency(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded',
            PaymentIdTok, MONEIPayment."Order Id", MONEITestLibrary.ToCents(MONEIPayment.Amount), 'SUCCEEDED', 'USD');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'A different currency');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure IncompleteAnswerPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a receipt is posted on an answer with no currency, so nothing was compared.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        MONEIHttpMock.EnqueuePaymentInCurrency(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-succeeded',
            PaymentIdTok, MONEIPayment."Order Id", MONEITestLibrary.ToCents(MONEIPayment.Amount), 'SUCCEEDED', '');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'An incomplete answer');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure MONEIErrorBeforeReceiptIsTransient()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a short MONEI outage between the two reads flags a paid row for review, so its receipt waits for a user.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        MONEIHttpMock.Enqueue(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'create-500');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        Assert.AreNotEqual('', MONEIPayment."Last Error", 'The MONEI error must be shown on the row.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A MONEI error must not stop polling.');
        Assert.IsFalse(MONEIPayment."Receipt Posted", 'Nothing may be posted without the second read.');
        Assert.AreEqual(0, CountPayments(MONEIPayment."Customer No."), 'No payment may be posted.');

        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        SyncRow(MONEIPayment);

        AssertRequests(4, 0);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'The next sync must post the receipt.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure RefundBetweenPhasesPostsNothing()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a payment refunded between the two phases is still booked.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-refunded', 'REFUNDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'A refund before the receipt');
        Assert.AreEqual(MONEIPayment.Status::Refunded, MONEIPayment.Status, 'The row must show the status that MONEI has now.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PartPaidInBCThenFullLinkPaidIsFlagged()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        PaymentEntry: Record "Cust. Ledger Entry";
    begin
        // Bug: a silent overpayment when the buyer pays the full link after a part payment in BC.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, Round(MONEIPayment.Amount / 2, 0.01));
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'The paid amount must be booked.');
        Assert.IsTrue(MONEIPayment."Needs Review", 'An overpayment must be flagged.');
        AssertInvoiceClosed(SalesInvoiceHeader);
        FindReceipt(MONEIPayment, PaymentEntry);
        Assert.AreNotEqual(0, PaymentEntry."Remaining Amount", 'The overpaid part must stay open on the payment.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure InvoiceClosedByOtherPaymentPostsUnapplied()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        PaymentEntry: Record "Cust. Ledger Entry";
    begin
        // Bug: the money is lost, or applied to the wrong entry, when the invoice was already paid another way.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, MONEIPayment.Amount);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'The paid amount must be booked.');
        Assert.IsTrue(MONEIPayment."Needs Review", 'An unapplied payment must be flagged.');
        FindReceipt(MONEIPayment, PaymentEntry);
        Assert.AreEqual(-MONEIPayment.Amount, PaymentEntry."Remaining Amount", 'The payment must stay fully unapplied.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PendingOnClosedInvoiceIsCanceled()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: the buyer pays an invoice that is already paid.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, MONEIPayment.Amount);
        EnqueueGet(MONEIPayment, 'get-pending', 'PENDING');
        EnqueueCancelled(MONEIPayment);

        SyncRow(MONEIPayment);

        AssertRequests(1, 1);
        Assert.AreEqual(MONEIPayment.Status::Canceled, MONEIPayment.Status, 'The canceled link must close the row.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A canceled link needs no review.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PendingWithChangedRemainingIsCanceled()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: an old link for the full amount stays payable after a part payment in BC.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, Round(MONEIPayment.Amount / 2, 0.01));
        EnqueueGet(MONEIPayment, 'get-pending', 'PENDING');
        EnqueueCancelled(MONEIPayment);

        SyncRow(MONEIPayment);

        AssertRequests(1, 1);
        Assert.AreEqual(MONEIPayment.Status::Canceled, MONEIPayment.Status, 'The canceled link must close the row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PendingAfterSentToCarteraIsCanceled()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        CustLedgerEntry: Record "Cust. Ledger Entry";
    begin
        // Bug: the buyer pays a bill that the bank also collects.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        CustLedgerEntry.SetRange("Document Type", CustLedgerEntry."Document Type"::Invoice);
        CustLedgerEntry.SetRange("Document No.", SalesInvoiceHeader."No.");
        CustLedgerEntry.FindFirst();
        CustLedgerEntry."Document Situation" := CustLedgerEntry."Document Situation"::Cartera;
        CustLedgerEntry.Modify();
        EnqueueGet(MONEIPayment, 'get-pending', 'PENDING');
        EnqueueCancelled(MONEIPayment);

        SyncRow(MONEIPayment);

        AssertRequests(1, 1);
        Assert.AreEqual(MONEIPayment.Status::Canceled, MONEIPayment.Status, 'The canceled link must close the row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ExpiredClosesRowWithoutReview()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: false alarms on the most common end of a link.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-expired', 'EXPIRED');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        Assert.AreEqual(MONEIPayment.Status::Expired, MONEIPayment.Status, 'An expired link must close the row.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'An expired link needs no review.');
        Assert.IsFalse(MONEIPayment.IsOpen(), 'An expired row must not be polled again.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure NotFoundClosesRowForReview()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: after a key change, rows of the other account are polled forever.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEIHttpMock.Enqueue(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'get-404');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        Assert.AreEqual(MONEIPayment.Status::"Not Found", MONEIPayment.Status, 'An unknown payment must close the row.');
        Assert.IsTrue(MONEIPayment."Needs Review", 'The merchant must check a payment that MONEI does not know.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure CancelConflictStillPendingStaysOpen()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a lost cancel race closes a payable link, or loops on cancel.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, MONEIPayment.Amount);
        EnqueueGet(MONEIPayment, 'get-pending', 'PENDING');
        MONEIHttpMock.Enqueue(HttpRequestType::POST, StrSubstNo(CancelRouteTok, PaymentIdTok), 'cancel-409');
        EnqueueGet(MONEIPayment, 'get-pending', 'PENDING');

        SyncRow(MONEIPayment);

        AssertRequests(2, 1);
        Assert.AreEqual(MONEIPayment.Status::Pending, MONEIPayment.Status, 'A link that is still pending must stay open, so the next run cancels it.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A lost cancel race needs no review.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure CancelRefusedBecausePaidPostsReceipt()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a payment made while the link was canceled is never booked.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEITestLibrary.PayInvoice(SalesInvoiceHeader, MONEIPayment.Amount);
        EnqueueGet(MONEIPayment, 'get-pending', 'PENDING');
        MONEIHttpMock.Enqueue(HttpRequestType::POST, StrSubstNo(CancelRouteTok, PaymentIdTok), 'cancel-400');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(3, 1);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'The payment must be booked.');
        Assert.AreEqual(MONEIPayment.Status::Succeeded, MONEIPayment.Status, 'A paid row must not be marked Canceled.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure FailedClosesRowForReview()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a declined link is polled forever, and the merchant is never told to send the invoice again.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-failed', 'FAILED');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        Assert.AreEqual(MONEIPayment.Status::Failed, MONEIPayment.Status, 'A failed payment must close the row.');
        Assert.IsTrue(MONEIPayment."Needs Review", 'The merchant must be told to send the invoice again.');
        Assert.IsFalse(MONEIPayment.IsOpen(), 'A failed row must not be polled again.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PartiallyRefundedIsFlaggedWithoutReceipt()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: money kept by the merchant is never booked, or a refunded amount is booked in full.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-partially-refunded', 'PARTIALLY_REFUNDED');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'A partly refunded payment');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PendingProcessingStaysOpen()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: false alarms while the buyer is paying.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-pending-processing', 'PENDING_PROCESSING');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        Assert.AreEqual(MONEIPayment.Status::"Pending Processing", MONEIPayment.Status, 'A payment in flight must stay open.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A payment in flight needs no review.');
        Assert.IsTrue(MONEIPayment.IsOpen(), 'A payment in flight must be polled again.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure UnknownStatusIsFlaggedAndKept()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a new MONEI status leaves the row stuck, or silently pending.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-unknown-status', 'SOMETHING_NEW');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'An unknown status');
        Assert.AreEqual(MONEIPayment.Status::Unknown, MONEIPayment.Status, 'The row must show the unknown status.');
        Assert.IsTrue(MONEIPayment.IsOpen(), 'A row with an unknown status must be kept open.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure PostingDateNotAllowedIsFlagged()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: a receipt that cannot post stalls silently and is retried forever.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        LibraryERM.SetAllowPostingFromTo(Today() + 1, Today() + 30);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        AssertReviewWithoutReceipt(MONEIPayment, 'A posting error');
        Assert.AreNotEqual('', MONEIPayment."Last Error", 'The posting error must be shown on the row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure MONEIErrorIsTransient()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
    begin
        // Bug: one MONEI outage flags every row and stops polling.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEIPayment."Next Check At" := CurrentDateTime() - 3600000;
        MONEIPayment.Modify();
        MONEIHttpMock.Enqueue(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'create-500');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        Assert.AreNotEqual('', MONEIPayment."Last Error", 'The MONEI error must be shown on the row.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A MONEI error must not stop polling.');
        Assert.AreEqual(MONEIPayment.Status::Pending, MONEIPayment.Status, 'A MONEI error must not change the status.');
        MONEITestLibrary.AssertNearNowInMinutes(MONEIPayment."Next Check At", 5, 'The next check must be in 5 minutes.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure MONEIErrorOnPaidRowPostsNothingAndIsTransient()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        PaymentCount: Integer;
    begin
        // Bug: a MONEI outage flags a row that a reprint already found paid, so its receipt is never posted.
        Initialize();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        MONEIPayment.Status := MONEIPayment.Status::Succeeded;
        MONEIPayment.Modify();
        PaymentCount := CountPayments(MONEIPayment."Customer No.");
        MONEIHttpMock.Enqueue(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), 'create-500');

        SyncRow(MONEIPayment);

        AssertRequests(1, 0);
        Assert.AreNotEqual('', MONEIPayment."Last Error", 'The MONEI error must be shown on the row.');
        Assert.IsFalse(MONEIPayment."Needs Review", 'A MONEI error must not stop polling.');
        Assert.IsFalse(MONEIPayment."Receipt Posted", 'Nothing may be posted without a fresh read.');
        Assert.AreEqual(PaymentCount, CountPayments(MONEIPayment."Customer No."), 'No payment may be posted.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure GLClearingAccountGetsBalancingEntry()
    var
        MONEISetup: Record "MONEI Setup";
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MONEIPayment: Record "MONEI Payment";
        GLEntry: Record "G/L Entry";
        GLAccountNo: Code[20];
    begin
        // Bug: a receipt is booked to the wrong account type when the clearing account is a G/L account.
        Initialize();
        GLAccountNo := LibraryERM.CreateGLAccountNoWithDirectPosting();
        MONEISetup.Get();
        MONEISetup."Clearing Account Type" := MONEISetup."Clearing Account Type"::"G/L Account";
        MONEISetup."Clearing Account No." := GLAccountNo;
        MONEISetup.Modify();
        CreateLinkedInvoice(SalesInvoiceHeader, MONEIPayment);
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MONEIPayment, 'get-succeeded', 'SUCCEEDED');

        SyncRow(MONEIPayment);

        AssertRequests(2, 0);
        Assert.IsTrue(MONEIPayment."Receipt Posted", 'The receipt must be posted.');
        GLEntry.SetRange("G/L Account No.", GLAccountNo);
        GLEntry.SetRange("Document No.", MONEIPayment."Posted Document No.");
        Assert.IsTrue(GLEntry.FindFirst(), 'The balancing entry must go to the clearing G/L account.');
        Assert.AreEqual(MONEIPayment.Amount, GLEntry.Amount, 'The clearing G/L account must receive the paid amount.');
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
        // Set directly: these tests cover Sync, not the checks of Enabled.
        MONEISetup.Enabled := true;
        MONEISetup."Always Include on Documents" := true;
        MONEISetup."Link Grace Days" := 30;
        MONEISetup."Clearing Account Type" := MONEISetup."Clearing Account Type"::"Bank Account";
        MONEISetup."Clearing Account No." := ClearingBankAccountNo;
        MONEISetup."Payment Nos." := PaymentNos;
        MONEISetup.Modify();

        Commit();
    end;

    // The row comes from GetLink, as in real use, so its order ID, amount and customer are the real ones.
    local procedure CreateLinkedInvoice(var SalesInvoiceHeader: Record "Sales Invoice Header"; var MONEIPayment: Record "MONEI Payment")
    var
        SalesHeader: Record "Sales Header";
        SalesLine: Record "Sales Line";
    begin
        LibrarySales.CreateSalesDocumentWithItem(SalesHeader, SalesLine, SalesHeader."Document Type"::Invoice, '', '', 1, '', 0D);
        PostAndLink(SalesHeader, SalesInvoiceHeader, MONEIPayment);
    end;

    local procedure PostAndLink(var SalesHeader: Record "Sales Header"; var SalesInvoiceHeader: Record "Sales Invoice Header"; var MONEIPayment: Record "MONEI Payment")
    var
        PaymentMethod: Record "Payment Method";
    begin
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

        MONEIHttpMock.EnqueuePayment(HttpRequestType::POST, CreateRouteTok, 'create', PaymentIdTok, FixtureOrderIdTok, 110, 'PENDING');
        Assert.AreNotEqual('', MONEIPayments.GetLink(SalesInvoiceHeader), 'Precondition: the first render must create the link.');
        MONEIHttpMock.Reset();

        MONEIPayment.SetRange("Payment Id", PaymentIdTok);
        MONEIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        MONEIPayment.FindFirst();
    end;

    // Prices include VAT, so the remaining amount of the invoice is AmountInclVAT whatever the VAT rate.
    local procedure CreateLinkedInvoiceInclVAT(AmountInclVAT: Decimal; var SalesInvoiceHeader: Record "Sales Invoice Header"; var MONEIPayment: Record "MONEI Payment")
    var
        SalesHeader: Record "Sales Header";
        SalesLine: Record "Sales Line";
    begin
        LibrarySales.CreateSalesHeader(SalesHeader, SalesHeader."Document Type"::Invoice, '');
        SalesHeader.Validate("Prices Including VAT", true);
        SalesHeader.Modify(true);
        LibrarySales.CreateSalesLine(SalesLine, SalesHeader, SalesLine.Type::Item, LibraryInventory.CreateItemNo(), 1);
        SalesLine.Validate("Unit Price", AmountInclVAT);
        SalesLine.Modify(true);
        PostAndLink(SalesHeader, SalesInvoiceHeader, MONEIPayment);
        Assert.AreEqual(AmountInclVAT, MONEIPayment.Amount, 'Precondition: the link must be for the invoice total.');
    end;

    local procedure SyncRow(var MONEIPayment: Record "MONEI Payment")
    begin
        // Sync runs from the job queue or Check now, never inside a write transaction.
        Commit();
        MONEIPayments.Sync(MONEIPayment);
        MONEIPayment.Get(MONEIPayment."Entry No.");
    end;

    local procedure EnqueueGet(MONEIPayment: Record "MONEI Payment"; FixtureName: Text; Status: Text)
    begin
        MONEIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok), FixtureName,
            PaymentIdTok, MONEIPayment."Order Id", MONEITestLibrary.ToCents(MONEIPayment.Amount), Status);
    end;

    local procedure EnqueueCancelled(MONEIPayment: Record "MONEI Payment")
    begin
        MONEIHttpMock.EnqueuePayment(HttpRequestType::POST, StrSubstNo(CancelRouteTok, PaymentIdTok), 'cancel-200',
            PaymentIdTok, MONEIPayment."Order Id", MONEITestLibrary.ToCents(MONEIPayment.Amount), 'CANCELED');
    end;

    local procedure CountPayments(CustomerNo: Code[20]): Integer
    var
        CustLedgerEntry: Record "Cust. Ledger Entry";
    begin
        CustLedgerEntry.SetRange("Customer No.", CustomerNo);
        CustLedgerEntry.SetRange("Document Type", CustLedgerEntry."Document Type"::Payment);
        exit(CustLedgerEntry.Count());
    end;

    local procedure FindReceipt(MONEIPayment: Record "MONEI Payment"; var PaymentEntry: Record "Cust. Ledger Entry")
    begin
        PaymentEntry.SetRange("Customer No.", MONEIPayment."Customer No.");
        PaymentEntry.SetRange("Document Type", PaymentEntry."Document Type"::Payment);
        PaymentEntry.SetRange("Document No.", MONEIPayment."Posted Document No.");
        PaymentEntry.SetAutoCalcFields(Amount, "Remaining Amount");
        Assert.IsTrue(PaymentEntry.FindFirst(), StrSubstNo('No payment entry %1 for the receipt.', MONEIPayment."Posted Document No."));
        Assert.AreEqual(1, PaymentEntry.Count(), 'The receipt must be posted exactly once.');
    end;

    local procedure AssertInvoiceClosed(SalesInvoiceHeader: Record "Sales Invoice Header")
    var
        CustLedgerEntry: Record "Cust. Ledger Entry";
    begin
        CustLedgerEntry.SetRange("Customer No.", SalesInvoiceHeader."Bill-to Customer No.");
        CustLedgerEntry.SetRange("Document Type", CustLedgerEntry."Document Type"::Invoice);
        CustLedgerEntry.SetRange("Document No.", SalesInvoiceHeader."No.");
        CustLedgerEntry.FindFirst();
        Assert.IsFalse(CustLedgerEntry.Open, 'The invoice must be closed.');
    end;

    local procedure AssertReviewWithoutReceipt(MONEIPayment: Record "MONEI Payment"; CaseText: Text)
    begin
        Assert.IsTrue(MONEIPayment."Needs Review", StrSubstNo('%1 must flag the row for review.', CaseText));
        Assert.IsFalse(MONEIPayment."Receipt Posted", StrSubstNo('%1 must post no receipt.', CaseText));
        Assert.AreEqual('', MONEIPayment."Posted Document No.", StrSubstNo('%1 must post no document.', CaseText));
        Assert.AreEqual(0, CountPayments(MONEIPayment."Customer No."), StrSubstNo('%1 must post no customer payment.', CaseText));
    end;

    local procedure AssertRequests(Gets: Integer; Cancels: Integer)
    begin
        Assert.AreEqual(Gets, MONEIHttpMock.RequestCount(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentIdTok)), 'GET requests for the payment.');
        Assert.AreEqual(Cancels, MONEIHttpMock.RequestCount(HttpRequestType::POST, StrSubstNo(CancelRouteTok, PaymentIdTok)), 'Cancel requests for the payment.');
        Assert.AreEqual(0, MONEIHttpMock.RequestCount(HttpRequestType::POST, CreateRouteTok), 'Create requests.');
        Assert.AreEqual(0, MONEIHttpMock.UnmatchedCount(), 'Requests with no queued answer.');
    end;

    local procedure CallHandlerOnce()
    var
        MONEIAPIClient: Codeunit "MONEI API Client";
        Response: JsonObject;
    begin
        // The listed handler must run once, so the counts above are measured by a live handler.
        MONEIAPIClient.GetPayment('control', Response);
    end;

    [HttpClientHandler]
    procedure HttpHandler(Request: TestHttpRequestMessage; var Response: TestHttpResponseMessage): Boolean
    begin
        exit(MONEIHttpMock.HandleRequest(Request, Response));
    end;
}
