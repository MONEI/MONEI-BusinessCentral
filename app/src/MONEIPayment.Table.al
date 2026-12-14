namespace MONEI.Payments;

using Microsoft.Sales.Customer;
using Microsoft.Sales.History;

/// <summary>
/// One MONEI payment link of a posted sales invoice.
/// </summary>
table 70500001 "MONEI Payment"
{
    Caption = 'MONEI Payment';
    DataClassification = CustomerContent;
    Access = Internal;
    Extensible = false;
    LookupPageId = "MONEI Payments";
    DrillDownPageId = "MONEI Payments";

    fields
    {
        field(1; "Entry No."; Integer)
        {
            Caption = 'Entry No.';
            AutoIncrement = true;
            DataClassification = SystemMetadata;
        }
        field(2; "Payment Id"; Text[40])
        {
            Caption = 'Payment Id';
        }
        field(3; "Order Id"; Text[40])
        {
            Caption = 'Order Id';
        }
        field(4; "Invoice No."; Code[20])
        {
            Caption = 'Invoice No.';
            TableRelation = "Sales Invoice Header";
        }
        field(5; "Customer No."; Code[20])
        {
            Caption = 'Customer No.';
            TableRelation = Customer;
        }
        field(6; Amount; Decimal)
        {
            Caption = 'Amount';
            AutoFormatType = 1;
        }
        field(7; Status; Enum "MONEI Payment Status")
        {
            Caption = 'Status';
        }
        field(8; Link; Text[2048])
        {
            Caption = 'Link';
            ExtendedDatatype = URL;
        }
        field(9; "Expires At"; DateTime)
        {
            Caption = 'Expires At';
        }
        field(10; "Created At"; DateTime)
        {
            Caption = 'Created At';
        }
        field(11; "Live Mode"; Boolean)
        {
            Caption = 'Live Mode';
        }
        field(12; "Next Check At"; DateTime)
        {
            Caption = 'Next Check At';
        }
        field(13; "Receipt Posted"; Boolean)
        {
            Caption = 'Receipt Posted';
        }
        field(14; "Posted Document No."; Code[20])
        {
            Caption = 'Posted Document No.';
        }
        field(15; "Needs Review"; Boolean)
        {
            Caption = 'Needs Review';
        }
        field(16; "Review Reason"; Text[250])
        {
            Caption = 'Review Reason';
        }
        field(17; "Last Error"; Text[2048])
        {
            Caption = 'Last Error';
        }
    }

    keys
    {
        key(PK; "Entry No.")
        {
            Clustered = true;
        }
        key(PaymentId; "Payment Id")
        {
        }
        key(InvoiceStatus; "Invoice No.", Status)
        {
        }
        key(NextCheck; "Next Check At")
        {
        }
    }

    trigger OnInsert()
    begin
        if Rec."Created At" = 0DT then
            Rec."Created At" := CurrentDateTime();
    end;

    var
        NotFoundReviewMsg: Label 'MONEI does not know this payment. The API key may be from another MONEI account.';

    /// <summary>
    /// Filters to open rows: no receipt posted, and a status that MONEI can still change. Matches IsOpen and the Open view of page MONEI Payments.
    /// </summary>
    procedure SetOpenFilter()
    begin
        Rec.SetRange("Receipt Posted", false);
        Rec.SetFilter(Status, '<>%1&<>%2&<>%3&<>%4',
            Rec.Status::Failed, Rec.Status::Canceled, Rec.Status::Expired, Rec.Status::"Not Found");
    end;

    /// <summary>
    /// True while the row has no receipt and a status that MONEI can still change. Matches SetOpenFilter.
    /// </summary>
    procedure IsOpen(): Boolean
    begin
        if Rec."Receipt Posted" then
            exit(false);
        exit(not (Rec.Status in [Rec.Status::Failed, Rec.Status::Canceled, Rec.Status::Expired, Rec.Status::"Not Found"]));
    end;

    procedure SetReview(Reason: Text)
    begin
        Rec."Needs Review" := true;
        Rec."Review Reason" := CopyStr(Reason, 1, MaxStrLen(Rec."Review Reason"));
    end;

    /// <summary>
    /// Removes the review flag after the user fixed the cause, and makes an open row due for the next sync at once.
    /// </summary>
    procedure ClearReview()
    begin
        Rec.ReadIsolation := IsolationLevel::UpdLock;
        Rec.Get(Rec."Entry No.");
        Rec."Needs Review" := false;
        Rec."Review Reason" := '';
        Rec."Next Check At" := CurrentDateTime();
        Rec.Modify();
    end;

    /// <summary>
    /// Closes the row for a payment that is not in the account of the current API key, and flags it for review.
    /// </summary>
    procedure SetNotFound()
    begin
        Rec.Status := Rec.Status::"Not Found";
        SetReview(NotFoundReviewMsg);
    end;
}
