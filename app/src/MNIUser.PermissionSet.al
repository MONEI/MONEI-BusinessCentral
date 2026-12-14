namespace MONEI.Payments;

permissionset 70500001 "MNI User"
{
    Caption = 'MONEI Payments - User';
    Assignable = true;
    Permissions =
        table "MNI Setup" = X,
        tabledata "MNI Setup" = R,
        table "MNI Payment" = X,
        tabledata "MNI Payment" = RIM,
        page "MNI Setup" = X,
        page "MNI Payments" = X,
        codeunit "MNI Setup Subscribers" = X,
        codeunit "MNI Payment Service Mgt." = X,
        codeunit "MNI Payments" = X,
        codeunit "MNI Sync Status" = X,
        codeunit "MNI Post Receipt" = X,
        codeunit "MNI Sync Job" = X,
        codeunit "MNI API Client" = X;
}
