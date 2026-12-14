namespace MONEI.Payments.E2E;

page 70500960 "MONEI E2E Helper"
{
    Caption = 'MONEI E2E Helper';
    PageType = Card;
    ApplicationArea = All;
    UsageCategory = Administration;

    layout
    {
        area(Content)
        {
            group(General)
            {
                Caption = 'General';

                field(AmountCents; AmountCents)
                {
                    Caption = 'Amount in Cents';
                    // Whole cents, so the value does not depend on the decimal separator of the user's region.
                    ToolTip = 'Specifies the EUR total, VAT included, of the invoice to post, in cents.';
                }
                field(CustomerEmail; CustomerEmail)
                {
                    Caption = 'Customer Email';
                    ToolTip = 'Specifies the email of the new ES customer of the invoice to post.';
                }
                field(InvoiceNo; InvoiceNo)
                {
                    Caption = 'Invoice No.';
                    ToolTip = 'Specifies the posted sales invoice whose state is read.';
                }
                // One group: the web client collapses later groups, and a collapsed field has no textbox.
                field(LastResult; LastResult)
                {
                    Caption = 'Last Result';
                    ToolTip = 'Specifies the result of the last action.';
                    Editable = false;
                }
            }
        }
    }

    actions
    {
        area(Processing)
        {
            action(CreatePostedInvoice)
            {
                Caption = 'Create Posted Invoice';
                ToolTip = 'Post an EUR sales invoice to a new ES customer, with MONEI as payment service.';
                Image = PostedOrder;

                trigger OnAction()
                var
                    MONEIE2EHelper: Codeunit "MONEI E2E Helper";
                begin
                    LastResult := MONEIE2EHelper.CreatePostedInvoice(AmountCents / 100, CustomerEmail);
                end;
            }
            action(ReadInvoiceState)
            {
                Caption = 'Read Invoice State';
                ToolTip = 'Show the MONEI payment rows and the customer ledger entries of the invoice as JSON.';
                Image = View;

                trigger OnAction()
                var
                    MONEIE2EHelper: Codeunit "MONEI E2E Helper";
                begin
                    LastResult := MONEIE2EHelper.ReadInvoiceState(InvoiceNo);
                end;
            }
        }
        area(Promoted)
        {
            actionref(CreatePostedInvoice_Promoted; CreatePostedInvoice)
            {
            }
            actionref(ReadInvoiceState_Promoted; ReadInvoiceState)
            {
            }
        }
    }

    var
        AmountCents: Integer;
        CustomerEmail: Text[80];
        InvoiceNo: Code[20];
        LastResult: Text;
}
