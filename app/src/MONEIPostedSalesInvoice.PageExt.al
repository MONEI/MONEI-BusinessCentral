namespace MONEI.Payments;

using Microsoft.Sales.History;

pageextension 70500000 "MONEI Posted Sales Invoice" extends "Posted Sales Invoice"
{
    actions
    {
        addlast(Navigation)
        {
            action(MONEIPayments)
            {
                ApplicationArea = All;
                Caption = 'MONEI payments';
                ToolTip = 'View the MONEI payment links of this invoice.';
                Image = Payment;
                RunObject = page "MONEI Payments";
                RunPageLink = "Invoice No." = field("No.");
            }
        }
    }
}
