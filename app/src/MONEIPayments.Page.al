namespace MONEI.Payments;

page 70500001 "MONEI Payments"
{
    Caption = 'MONEI Payments';
    PageType = List;
    SourceTable = "MONEI Payment";
    SourceTableView = sorting("Entry No.") order(descending);
    ApplicationArea = All;
    UsageCategory = Lists;
    Editable = false;
    InsertAllowed = false;
    ModifyAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            repeater(Payments)
            {
                field("Invoice No."; Rec."Invoice No.")
                {
                    ToolTip = 'Specifies the posted sales invoice that the payment link is for.';
                }
                field("Customer No."; Rec."Customer No.")
                {
                    ToolTip = 'Specifies the customer who pays the invoice.';
                }
                field(Amount; Rec.Amount)
                {
                    ToolTip = 'Specifies the amount in EUR that the customer pays through the link.';
                }
                field(Status; Rec.Status)
                {
                    ToolTip = 'Specifies the status of the payment at MONEI.';
                }
                field(Link; Rec.Link)
                {
                    ToolTip = 'Specifies the MONEI payment link. You can copy it and send it to the customer.';
                }
                field("Expires At"; Rec."Expires At")
                {
                    ToolTip = 'Specifies when the payment link stops working.';
                }
                field("Receipt Posted"; Rec."Receipt Posted")
                {
                    ToolTip = 'Specifies if the customer payment is posted.';
                }
                field("Posted Document No."; Rec."Posted Document No.")
                {
                    ToolTip = 'Specifies the document number of the posted customer payment.';
                }
                field("Needs Review"; Rec."Needs Review")
                {
                    ToolTip = 'Specifies if you must check this payment.';
                }
                field("Review Reason"; Rec."Review Reason")
                {
                    ToolTip = 'Specifies why you must check this payment.';
                }
                field("Last Error"; Rec."Last Error")
                {
                    ToolTip = 'Specifies the last error when Business Central checked this payment.';
                }
                field("Live Mode"; Rec."Live Mode")
                {
                    ToolTip = 'Specifies if the link was made with a live API key. A link made with a test key cannot be paid with real money.';
                }
                field("Created At"; Rec."Created At")
                {
                    ToolTip = 'Specifies when the payment link was made.';
                }
                field("Next Check At"; Rec."Next Check At")
                {
                    ToolTip = 'Specifies when Business Central checks this payment at MONEI next.';
                }
                field("Order Id"; Rec."Order Id")
                {
                    ToolTip = 'Specifies the order ID of the payment at MONEI.';
                }
                field("Payment Id"; Rec."Payment Id")
                {
                    ToolTip = 'Specifies the ID of the payment at MONEI.';
                }
            }
        }
    }

    actions
    {
        area(Processing)
        {
            action(CheckNow)
            {
                Caption = 'Check Now';
                ToolTip = 'Check all open payments at MONEI now, and post the customer payments that are paid. Payments that need review are skipped.';
                Image = Refresh;

                trigger OnAction()
                var
                    MONEISyncJob: Codeunit "MONEI Sync Job";
                begin
                    MONEISyncJob.CheckNow();
                    CurrPage.Update(false);
                end;
            }
            action(ClearReview)
            {
                Caption = 'Clear Review';
                ToolTip = 'Mark the selected payments as reviewed after you fixed the cause. Open payments are checked at MONEI again at the next sync.';
                Image = Approve;

                trigger OnAction()
                var
                    MONEIPayment: Record "MONEI Payment";
                begin
                    CurrPage.SetSelectionFilter(MONEIPayment);
                    MONEIPayment.SetRange("Needs Review", true);
                    if MONEIPayment.FindSet() then
                        repeat
                            MONEIPayment.ClearReview();
                        until MONEIPayment.Next() = 0;
                    CurrPage.Update(false);
                end;
            }
        }
        area(Promoted)
        {
            actionref(CheckNow_Promoted; CheckNow)
            {
            }
            actionref(ClearReview_Promoted; ClearReview)
            {
            }
        }
    }

    views
    {
        // Matches MONEI Payment.SetOpenFilter.
        view(Open)
        {
            Caption = 'Open';
            Filters = where("Receipt Posted" = const(false), Status = filter(<> Failed & <> Canceled & <> Expired & <> "Not Found"));
        }
        view(NeedsReview)
        {
            Caption = 'Needs Review';
            Filters = where("Needs Review" = const(true));
        }
    }
}
