namespace MONEI.Payments;

permissionset 70500001 "MONEI User"
{
    Caption = 'MONEI Payments - User';
    Assignable = true;
    Permissions =
        table "MONEI Setup" = X,
        tabledata "MONEI Setup" = R,
        table "MONEI Payment" = X,
        tabledata "MONEI Payment" = RIM,
        page "MONEI Setup" = X,
        page "MONEI Payments" = X,
        codeunit "MONEI Setup Subscribers" = X,
        codeunit "MONEI Payment Service Mgt." = X,
        codeunit "MONEI Payments" = X,
        codeunit "MONEI Sync Status" = X,
        codeunit "MONEI Post Receipt" = X,
        codeunit "MONEI Sync Job" = X,
        codeunit "MONEI API Client" = X;
}
