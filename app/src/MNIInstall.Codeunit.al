namespace MONEI.Payments;

codeunit 70500000 "MNI Install"
{
    Subtype = Install;
    Access = Internal;

    trigger OnInstallAppPerCompany()
    var
        MNISetup: Record "MNI Setup";
    begin
        if not MNISetup.Get() then begin
            MNISetup.Init();
            MNISetup.Insert();
        end;
    end;
}
