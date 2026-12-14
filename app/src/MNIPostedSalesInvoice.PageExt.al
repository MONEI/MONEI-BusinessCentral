namespace MONEI.Payments;

using Microsoft.Sales.History;

pageextension 70500000 "MNI Posted Sales Invoice" extends "Posted Sales Invoice"
{
    actions
    {
        addlast(Navigation)
        {
            action(MNIPayments)
            {
                ApplicationArea = All;
                Caption = 'MONEI payments';
                ToolTip = 'View the MONEI payment links of this invoice.';
                Image = Payment;
                RunObject = page "MNI Payments";
                RunPageLink = "Invoice No." = field("No.");
            }
        }
    }
}
