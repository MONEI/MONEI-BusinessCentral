namespace MONEI.Payments;

using System.Environment;

/// <summary>
/// Calls the MONEI payments API. Returns the HTTP status code and the response JSON; raises an error only when no response arrives.
/// </summary>
codeunit 70500004 "MONEI API Client"
{
    Access = Internal;

    var
        BaseUrlTok: Label 'https://api.monei.com/v1', Locked = true;
        // The name under which MONEI Setup stores the key.
        APIKeyStorageTok: Label 'MONEI-API-Key', Locked = true;
        APIKeyNotSetErr: Label 'The MONEI API key is not set. Set it on the MONEI Setup page.';
        UserAgentTok: Label 'MONEI/BusinessCentral/%1.%2.%3 (BC %4)', Locked = true, Comment = '%1, %2, %3 = app major, minor, build; %4 = Business Central build version';
        RequestFailedErr: Label 'Business Central could not reach MONEI: %1', Comment = '%1 = the error text of the failed request';
        RequestBlockedErr: Label 'The environment blocked the request to MONEI. Open Extension Management, choose Configure for MONEI Payments and turn on Allow HttpClient Requests.';
        HeaderNotAddedErr: Label 'The %1 header could not be added to the request to MONEI.', Comment = '%1 = the HTTP header name';

    procedure CreatePayment(Body: JsonObject; var Response: JsonObject): Integer
    var
        BodyText: Text;
    begin
        Body.WriteTo(BodyText);
        exit(Send('POST', '/payments', BodyText, Response));
    end;

    procedure GetPayment(PaymentId: Text; var Response: JsonObject): Integer
    begin
        exit(Send('GET', '/payments/' + PaymentId, '', Response));
    end;

    procedure CancelPayment(PaymentId: Text; var Response: JsonObject): Integer
    begin
        exit(Send('POST', '/payments/' + PaymentId + '/cancel', '{}', Response));
    end;

    [NonDebuggable]
    local procedure Send(HttpMethod: Text; Path: Text; BodyText: Text; var Response: JsonObject): Integer
    var
        Client: HttpClient;
        Request: HttpRequestMessage;
        HttpResponse: HttpResponseMessage;
        RequestContent: HttpContent;
        RequestHeaders: HttpHeaders;
        ContentHeaders: HttpHeaders;
        ResponseText: Text;
        APIKey: SecretText;
    begin
        Clear(Response);
        if not IsolatedStorage.Get(APIKeyStorageTok, DataScope::Company, APIKey) then
            Error(APIKeyNotSetErr);
        Request.Method(HttpMethod);
        Request.SetRequestUri(BaseUrlTok + Path);
        Request.GetHeaders(RequestHeaders);
        // Without validation: the User-Agent product token holds two slashes, and the key has no auth scheme.
        if not RequestHeaders.TryAddWithoutValidation('Authorization', APIKey) then
            Error(HeaderNotAddedErr, 'Authorization');
        if not RequestHeaders.TryAddWithoutValidation('User-Agent', GetUserAgent()) then
            Error(HeaderNotAddedErr, 'User-Agent');
        if HttpMethod = 'POST' then begin
            RequestContent.WriteFrom(BodyText);
            RequestContent.GetHeaders(ContentHeaders);
            if ContentHeaders.Contains('Content-Type') then
                ContentHeaders.Remove('Content-Type');
            ContentHeaders.Add('Content-Type', 'application/json');
            Request.Content := RequestContent;
        end;

        // 15 seconds, not the default 100: GetLink waits for the call while the invoice renders.
        Client.Timeout(15000);
        if not Client.Send(Request, HttpResponse) then begin
            if HttpResponse.IsBlockedByEnvironment() then
                Error(RequestBlockedErr);
            Error(RequestFailedErr, GetLastErrorText());
        end;

        // A gateway error page is not JSON: the caller gets the status code and an empty object.
        HttpResponse.Content.ReadAs(ResponseText);
        if not Response.ReadFrom(ResponseText) then
            Clear(Response);
        exit(HttpResponse.HttpStatusCode());
    end;

    // MONEI reads trace details from this header: at most 3 version parts, and no parentheses or slashes in the comment.
    local procedure GetUserAgent(): Text
    var
        ApplicationSystemConstants: Codeunit "Application System Constants";
        AppInfo: ModuleInfo;
        AppVersion: Version;
    begin
        NavApp.GetCurrentModuleInfo(AppInfo);
        AppVersion := AppInfo.AppVersion();
        exit(StrSubstNo(UserAgentTok,
            Format(AppVersion.Major(), 0, 9), Format(AppVersion.Minor(), 0, 9), Format(AppVersion.Build(), 0, 9),
            ApplicationSystemConstants.BuildFileVersion()));
    end;
}
