namespace MONEI.Payments;

using System.DataAdministration;
using System.Environment.Configuration;

codeunit 70500001 "MONEI Setup Subscribers"
{
    Access = Internal;

    var
        SetupTitleTxt: Label 'MONEI Payments';
        SetupShortTitleTxt: Label 'MONEI Payments';
        SetupDescriptionTxt: Label 'Set up MONEI payment links on posted sales invoices.';
        SetupKeywordsTxt: Label 'MONEI, payment, link, Bizum, card';

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Guided Experience", 'OnRegisterManualSetup', '', false, false)]
    local procedure RegisterManualSetup()
    var
        GuidedExperience: Codeunit "Guided Experience";
    begin
        GuidedExperience.InsertManualSetup(
            SetupTitleTxt, SetupShortTitleTxt, SetupDescriptionTxt, 5, ObjectType::Page,
            Page::"MONEI Setup", "Manual Setup Category"::Service, SetupKeywordsTxt);
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Environment Cleanup", 'OnClearCompanyConfig', '', false, false)]
    local procedure ClearCompanyConfig(CompanyName: Text; SourceEnv: Enum "Environment Type"; DestinationEnv: Enum "Environment Type")
    var
        MONEISetup: Record "MONEI Setup";
    begin
        MONEISetup.ClearForEnvironmentCopy();
    end;
}
