namespace MONEI.Payments;

permissionset 70500000 "MONEI Admin"
{
    Caption = 'MONEI Payments - Admin';
    Assignable = true;
    IncludedPermissionSets = "MONEI User";
    Permissions =
        tabledata "MONEI Setup" = RIMD,
        tabledata "MONEI Payment" = RIMD;
}
