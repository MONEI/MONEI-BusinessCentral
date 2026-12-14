namespace MONEI.Payments;

permissionset 70500000 "MNI Admin"
{
    Caption = 'MONEI Payments - Admin';
    Assignable = true;
    IncludedPermissionSets = "MNI User";
    Permissions =
        tabledata "MNI Setup" = RIMD,
        tabledata "MNI Payment" = RIMD;
}
