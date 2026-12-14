namespace MONEI.Payments;

enum 70500000 "MONEI Payment Status"
{
    Caption = 'MONEI Payment Status';
    Extensible = false;
    Access = Internal;

    value(0; Pending)
    {
        Caption = 'Pending';
    }
    value(1; "Pending Processing")
    {
        Caption = 'Pending Processing';
    }
    value(2; Authorized)
    {
        Caption = 'Authorized';
    }
    value(3; Succeeded)
    {
        Caption = 'Succeeded';
    }
    value(4; "Paid Out")
    {
        Caption = 'Paid Out';
    }
    value(5; Failed)
    {
        Caption = 'Failed';
    }
    value(6; Canceled)
    {
        Caption = 'Canceled';
    }
    value(7; Expired)
    {
        Caption = 'Expired';
    }
    value(8; "Not Found")
    {
        Caption = 'Not Found';
    }
    value(9; Refunded)
    {
        Caption = 'Refunded';
    }
    value(10; "Partially Refunded")
    {
        Caption = 'Partially Refunded';
    }
    value(11; Unknown)
    {
        Caption = 'Unknown';
    }
}
