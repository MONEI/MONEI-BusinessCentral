namespace MONEI.Payments;

codeunit 70500000 "MONEI Install"
{
    Subtype = Install;
    Access = Internal;

    trigger OnInstallAppPerCompany()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        if not MONEISetup.Get() then begin
            MONEISetup.Init();
            MONEISetup.Insert();
        end;
    end;
}
