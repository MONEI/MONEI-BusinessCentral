namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Foundation.Company;
using Microsoft.Sales.Customer;
using Microsoft.Sales.Document;
using Microsoft.Sales.History;
using MONEI.Payments;
using System.TestLibraries.Utilities;
using System.Threading;

codeunit 70500904 "MNI Sync Job Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;
    TestHttpRequestPolicy = BlockOutboundRequests;

    var
        Assert: Codeunit "Library Assert";
        LibrarySales: Codeunit "Library - Sales";
        LibraryERM: Codeunit "Library - ERM";
        LibraryERMCountryData: Codeunit "Library - ERM Country Data";
        MNIHttpMock: Codeunit "MNI Http Mock";
        MNITestLibrary: Codeunit "MNI Test Library";
        MNIPayments: Codeunit "MNI Payments";
        IsInitialized: Boolean;
        ClearingBankAccountNo: Code[20];
        PaymentNos: Code[20];
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;
        LiveKeyTok: Label 'pk_live_0123456789abcdef0123456789abcdef', Locked = true;
        FirstPaymentIdTok: Label '4444444444444444444444444444444444444444', Locked = true;
        SecondPaymentIdTok: Label '5555555555555555555555555555555555555555', Locked = true;
        CreateRouteTok: Label '/payments', Locked = true;
        PaymentRouteTok: Label '/payments/%1', Locked = true;
        FixtureOrderIdTok: Label 'FIX-order', Locked = true;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure FailedPostingDoesNotStopNextRow()
    var
        BlockedPayment: Record "MNI Payment";
        MNIPayment: Record "MNI Payment";
        Customer: Record Customer;
    begin
        // Bug: one row that cannot post stops the job, so no other receipt is posted.
        Initialize();
        CreateLinkedInvoice(FirstPaymentIdTok, BlockedPayment);
        CreateLinkedInvoice(SecondPaymentIdTok, MNIPayment);
        Customer.Get(BlockedPayment."Customer No.");
        Customer.Blocked := Customer.Blocked::All;
        Customer.Modify();
        // The blocked row is due first, so it runs before the other row.
        SetDue(BlockedPayment, -120);
        SetDue(MNIPayment, -60);
        EnqueueGet(BlockedPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(BlockedPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');

        RunJob();

        BlockedPayment.Get(BlockedPayment."Entry No.");
        Assert.IsTrue(BlockedPayment."Needs Review", 'The row of the blocked customer must be flagged.');
        Assert.IsFalse(BlockedPayment."Receipt Posted", 'The blocked customer gets no receipt.');
        MNIPayment.Get(MNIPayment."Entry No.");
        Assert.IsTrue(MNIPayment."Receipt Posted", 'The next row must still get its receipt.');
        Assert.AreEqual(2, GetCount(FirstPaymentIdTok), 'GET requests for the blocked row.');
        Assert.AreEqual(2, GetCount(SecondPaymentIdTok), 'GET requests for the next row.');
        Assert.AreEqual(0, MNIHttpMock.UnmatchedCount(), 'Requests with no queued answer.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure NextCheckFollowsLinkAge()
    var
        OldPayment: Record "MNI Payment";
        NewPayment: Record "MNI Payment";
    begin
        // Bug: links older than 7 days are checked every 5 minutes and flood the API, or new links wait an hour for their receipt.
        Initialize();
        CreateLinkedInvoice(FirstPaymentIdTok, OldPayment);
        CreateLinkedInvoice(SecondPaymentIdTok, NewPayment);
        OldPayment."Created At" := CurrentDateTime() - 8 * 86400000;
        OldPayment.Modify();
        SetDue(OldPayment, -1);
        SetDue(NewPayment, -1);
        EnqueueGet(OldPayment, 'get-pending', 'PENDING');
        EnqueueGet(NewPayment, 'get-pending', 'PENDING');

        RunJob();

        OldPayment.Get(OldPayment."Entry No.");
        NewPayment.Get(NewPayment."Entry No.");
        MNITestLibrary.AssertNearNowInMinutes(OldPayment."Next Check At", 60, 'A link 8 days old must be checked again in 1 hour.');
        MNITestLibrary.AssertNearNowInMinutes(NewPayment."Next Check At", 5, 'A link made today must be checked again in 5 minutes.');
        Assert.AreEqual(1, GetCount(FirstPaymentIdTok), 'GET requests for the old row.');
        Assert.AreEqual(1, GetCount(SecondPaymentIdTok), 'GET requests for the new row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure ClearReviewLetsNextJobPostReceipt()
    var
        MNIPayment: Record "MNI Payment";
        MNIPaymentsPage: TestPage "MNI Payments";
    begin
        // Bug: after the user opens the posting period, a flagged paid row never gets its receipt.
        Initialize();
        CreateLinkedInvoice(FirstPaymentIdTok, MNIPayment);
        SetDue(MNIPayment, -1);
        LibraryERM.SetAllowPostingFromTo(Today() + 1, Today() + 30);
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');
        RunJob();
        MNIPayment.Get(MNIPayment."Entry No.");
        Assert.IsTrue(MNIPayment."Needs Review", 'Precondition: the failed posting must flag the row.');
        Assert.AreEqual(MNIPayment.Status::Succeeded, MNIPayment.Status, 'Precondition: the row must be paid.');

        LibraryERM.SetAllowPostingFromTo(0D, 0D);
        Commit();
        MNIPaymentsPage.OpenView();
        MNIPaymentsPage.GoToRecord(MNIPayment);
        MNIPaymentsPage.ClearReview.Invoke();
        MNIPaymentsPage.Close();
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');

        RunJob();

        MNIPayment.Get(MNIPayment."Entry No.");
        Assert.IsTrue(MNIPayment."Receipt Posted", 'The job after Clear review must post the receipt.');
        Assert.IsFalse(MNIPayment."Needs Review", 'The posted row needs no review.');
        Assert.AreEqual(4, GetCount(FirstPaymentIdTok), 'GET requests for the row.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure OtherModeRowIsNotPolled()
    var
        MNISetup: Record "MNI Setup";
        TestModePayment: Record "MNI Payment";
        LivePayment: Record "MNI Payment";
    begin
        // Bug: after a switch to the live key, the job reads test payments with it, gets 404 and closes them.
        Initialize();
        CreateLinkedInvoice(FirstPaymentIdTok, TestModePayment);
        MNISetup.Get();
        MNISetup.SetAPIKey(LiveKeyTok);
        CreateLiveLinkedInvoice(SecondPaymentIdTok, LivePayment);
        SetDue(TestModePayment, -1);
        SetDue(LivePayment, -1);
        EnqueueGet(LivePayment, 'get-pending', 'PENDING');

        RunJob();

        Assert.AreEqual(0, GetCount(FirstPaymentIdTok), 'The test-mode row must not be read with the live key.');
        Assert.AreEqual(1, GetCount(SecondPaymentIdTok), 'The live row must be read.');
        Assert.AreEqual(0, MNIHttpMock.UnmatchedCount(), 'Requests with no queued answer.');
        TestModePayment.Get(TestModePayment."Entry No.");
        Assert.AreEqual(TestModePayment.Status::Pending, TestModePayment.Status, 'The test-mode row must stay as it was.');
        Assert.IsFalse(TestModePayment."Needs Review", 'The test-mode row must not be flagged.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure RowDueLaterIsSkippedByJobAndCheckedByCheckNow()
    var
        MNIPayment: Record "MNI Payment";
        MNIPaymentsPage: TestPage "MNI Payments";
    begin
        // Bug: the job polls rows before they are due, or Check now waits for Next Check At and does nothing.
        Initialize();
        CreateLinkedInvoice(FirstPaymentIdTok, MNIPayment);
        SetDue(MNIPayment, 30);

        RunJob();
        Assert.AreEqual(0, GetCount(FirstPaymentIdTok), 'The job must skip a row that is not due.');

        EnqueueGet(MNIPayment, 'get-expired', 'EXPIRED');
        Commit();
        MNIPaymentsPage.OpenView();
        MNIPaymentsPage.CheckNow.Invoke();
        MNIPaymentsPage.Close();

        Assert.AreEqual(1, GetCount(FirstPaymentIdTok), 'Check now must read the row.');
        MNIPayment.Get(MNIPayment."Entry No.");
        Assert.AreEqual(MNIPayment.Status::Expired, MNIPayment.Status, 'Check now must store the status from MONEI.');
    end;

    [Test]
    [HandlerFunctions('SyncScheduledMessageHandler')]
    procedure ScheduleSyncMakesOneEntryEvery5Minutes()
    var
        JobQueueEntry: Record "Job Queue Entry";
        MNIJobQueueMock: Codeunit "MNI Job Queue Mock";
        MNISetupPage: TestPage "MNI Setup";
    begin
        // Bug: the job runs only from 08:00 or once a day, or each click adds another entry that polls the same rows,
        // or after one job error Schedule sync does nothing and receipts stop.
        Initialize();
        JobQueueEntry.SetRange("Object Type to Run", JobQueueEntry."Object Type to Run"::Codeunit);
        JobQueueEntry.SetRange("Object ID to Run", Codeunit::"MNI Sync Job");
        JobQueueEntry.DeleteAll();
        BindSubscription(MNIJobQueueMock);

        MNISetupPage.OpenEdit();
        MNISetupPage.ScheduleSync.Invoke();
        MNISetupPage.ScheduleSync.Invoke();
        MNISetupPage.Close();

        Assert.AreEqual(1, JobQueueEntry.Count(), 'Two clicks must leave one job queue entry.');
        JobQueueEntry.FindFirst();
        Assert.IsTrue(JobQueueEntry."Recurring Job", 'The entry must be recurring.');
        Assert.AreEqual(5, JobQueueEntry."No. of Minutes between Runs", 'The entry must run every 5 minutes.');
        Assert.AreEqual(0T, JobQueueEntry."Starting Time", 'The entry must run around the clock.');
        Assert.AreEqual(JobQueueEntry.Status::Ready, JobQueueEntry.Status, 'The entry must be ready to run.');

        JobQueueEntry.Status := JobQueueEntry.Status::Error;
        JobQueueEntry.Modify();
        MNISetupPage.OpenEdit();
        MNISetupPage.ScheduleSync.Invoke();
        MNISetupPage.Close();

        Assert.AreEqual(1, JobQueueEntry.Count(), 'A restart must not add an entry.');
        JobQueueEntry.FindFirst();
        Assert.AreEqual(JobQueueEntry.Status::Ready, JobQueueEntry.Status, 'Schedule sync must restart an entry that stopped on an error.');
    end;

    [Test]
    [HandlerFunctions('HttpHandler')]
    procedure JobPostsReceiptWhileDisabledUntilKeyIsCleared()
    var
        MNISetup: Record "MNI Setup";
        MNIPayment: Record "MNI Payment";
        OtherPayment: Record "MNI Payment";
    begin
        // Bug: links already sent stop posting receipts after the merchant turns MONEI off, or Clear API Key does not stop the polling.
        Initialize();
        CreateLinkedInvoice(FirstPaymentIdTok, MNIPayment);
        CreateLinkedInvoice(SecondPaymentIdTok, OtherPayment);
        MNISetup.Get();
        MNISetup.Enabled := false;
        MNISetup.Modify();
        SetDue(MNIPayment, -1);
        SetDue(OtherPayment, 30);
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');
        EnqueueGet(MNIPayment, 'get-succeeded', 'SUCCEEDED');

        RunJob();

        MNIPayment.Get(MNIPayment."Entry No.");
        Assert.IsTrue(MNIPayment."Receipt Posted", 'A paid link must get its receipt while MONEI is turned off.');

        MNISetup.Get();
        MNISetup.ClearAPIKey();
        SetDue(OtherPayment, -1);

        RunJob();

        // A sync without a key fails before the request and writes the error on the row, so the row shows whether the job touched it.
        OtherPayment.Get(OtherPayment."Entry No.");
        Assert.AreEqual('', OtherPayment."Last Error", 'With no API key, the job must not sync any row.');
    end;

    local procedure Initialize()
    var
        MNISetup: Record "MNI Setup";
        MNIPayment: Record "MNI Payment";
        CompanyInformation: Record "Company Information";
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        MNIHttpMock.Reset();
        // The job reads the whole table, and other test codeunits commit their rows.
        MNIPayment.DeleteAll();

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

        if not MNISetup.Get() then begin
            MNISetup.Init();
            MNISetup.Insert();
        end;
        MNISetup.SetAPIKey(TestKeyTok);
        // Set directly: these tests cover the job, not the checks of Enabled.
        MNISetup.Enabled := true;
        MNISetup."Always Include on Documents" := true;
        MNISetup."Link Grace Days" := 30;
        MNISetup."Clearing Account Type" := MNISetup."Clearing Account Type"::"Bank Account";
        MNISetup."Clearing Account No." := ClearingBankAccountNo;
        MNISetup."Payment Nos." := PaymentNos;
        MNISetup.Modify();

        Commit();
    end;

    // The row comes from GetLink, as in real use, so its order ID, amount and customer are the real ones.
    local procedure CreateLinkedInvoice(PaymentId: Text; var MNIPayment: Record "MNI Payment")
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        PostInvoice(SalesInvoiceHeader);
        MNIHttpMock.EnqueuePayment(HttpRequestType::POST, CreateRouteTok, 'create', PaymentId, FixtureOrderIdTok, 110, 'PENDING');
        FinishLink(SalesInvoiceHeader, PaymentId, MNIPayment);
    end;

    local procedure CreateLiveLinkedInvoice(PaymentId: Text; var MNIPayment: Record "MNI Payment")
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        PostInvoice(SalesInvoiceHeader);
        MNIHttpMock.EnqueueLivePayment(HttpRequestType::POST, CreateRouteTok, 'create', PaymentId, FixtureOrderIdTok, 110, 'PENDING');
        FinishLink(SalesInvoiceHeader, PaymentId, MNIPayment);
    end;

    local procedure PostInvoice(var SalesInvoiceHeader: Record "Sales Invoice Header")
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

    local procedure FinishLink(SalesInvoiceHeader: Record "Sales Invoice Header"; PaymentId: Text; var MNIPayment: Record "MNI Payment")
    begin
        Assert.AreNotEqual('', MNIPayments.GetLink(SalesInvoiceHeader), 'Precondition: the first render must create the link.');
        MNIHttpMock.Reset();
        MNIPayment.SetRange("Payment Id", PaymentId);
        MNIPayment.SetRange("Invoice No.", SalesInvoiceHeader."No.");
        MNIPayment.FindFirst();
    end;

    local procedure SetDue(var MNIPayment: Record "MNI Payment"; MinutesFromNow: Integer)
    begin
        MNIPayment.Get(MNIPayment."Entry No.");
        MNIPayment."Next Check At" := CurrentDateTime() + MinutesFromNow * 60000;
        MNIPayment.Modify();
    end;

    local procedure RunJob()
    var
        JobQueueEntry: Record "Job Queue Entry";
    begin
        // The job runs in its own session, never inside a write transaction.
        Commit();
        Codeunit.Run(Codeunit::"MNI Sync Job", JobQueueEntry);
    end;

    local procedure EnqueueGet(MNIPayment: Record "MNI Payment"; FixtureName: Text; Status: Text)
    begin
        MNIHttpMock.EnqueuePayment(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, MNIPayment."Payment Id"), FixtureName,
            MNIPayment."Payment Id", MNIPayment."Order Id", MNIPayments.ToMinorUnits(MNIPayment.Amount), Status);
    end;

    local procedure GetCount(PaymentId: Text): Integer
    begin
        exit(MNIHttpMock.RequestCount(HttpRequestType::GET, StrSubstNo(PaymentRouteTok, PaymentId)));
    end;

    [HttpClientHandler]
    procedure HttpHandler(Request: TestHttpRequestMessage; var Response: TestHttpResponseMessage): Boolean
    begin
        exit(MNIHttpMock.HandleRequest(Request, Response));
    end;

    [MessageHandler]
    procedure SyncScheduledMessageHandler(Message: Text[1024])
    begin
    end;
}
