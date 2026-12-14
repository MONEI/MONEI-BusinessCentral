namespace MONEI.Payments.Tests;

using Microsoft.Finance.GeneralLedger.Journal;
using Microsoft.Sales.History;
using System.TestLibraries.Utilities;

/// <summary>
/// Helpers that several test codeunits share.
/// </summary>
codeunit 70500952 "MONEI Test Library"
{
    var
        Assert: Codeunit "Library Assert";
        LibrarySales: Codeunit "Library - Sales";

    procedure PayInvoice(SalesInvoiceHeader: Record "Sales Invoice Header"; Amount: Decimal)
    var
        GenJournalLine: Record "Gen. Journal Line";
    begin
        LibrarySales.CreatePaymentAndApplytoInvoice(GenJournalLine, SalesInvoiceHeader."Bill-to Customer No.", SalesInvoiceHeader."No.", -Amount);
    end;

    // Written apart from the app's ToMinorUnits, so a test that uses it does not check the app against itself.
    procedure ToCents(Amount: Decimal) Cents: Integer
    begin
        Evaluate(Cents, Format(Round(Amount * 100, 1), 0, 9));
    end;

    procedure AssertNearNowInMinutes(Actual: DateTime; Minutes: Integer; FailureText: Text)
    var
        Milliseconds: BigInteger;
    begin
        Milliseconds := 60000;
        AssertNearNow(Actual, Milliseconds * Minutes, FailureText);
    end;

    procedure AssertNearNowInDays(Actual: DateTime; Days: Integer; FailureText: Text)
    var
        Milliseconds: BigInteger;
    begin
        Milliseconds := 86400000;
        AssertNearNow(Actual, Milliseconds * Days, FailureText);
    end;

    // Within one minute of now plus the offset.
    local procedure AssertNearNow(Actual: DateTime; Milliseconds: BigInteger; FailureText: Text)
    var
        Expected: DateTime;
    begin
        Expected := CurrentDateTime() + Milliseconds;
        Assert.IsTrue((Actual >= Expected - 60000) and (Actual <= Expected + 60000), StrSubstNo('%1 Expected about %2, got %3.', FailureText, Expected, Actual));
    end;
}
