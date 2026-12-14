namespace MONEI.Payments.Tests;

/// <summary>
/// Answers MONEI API requests in tests with the responses captured in test/fixtures.
/// Each test codeunit forwards its [HttpClientHandler] procedure to HandleRequest.
/// The handler cannot see request headers or bodies, so tests assert on routes and counts here, and on what the app stored.
/// </summary>
codeunit 70500950 "MONEI Http Mock"
{
    var
        RouteKeys: List of [Text];
        StatusCodes: List of [Integer];
        Bodies: List of [Text];
        Served: List of [Boolean];
        RequestCounts: Dictionary of [Text, Integer];
        UnmatchedRequests: Integer;
        BaseUrlTok: Label 'https://api.monei.com/v1', Locked = true;
        RouteKeyTok: Label '%1 %2', Locked = true, Comment = '%1 = HTTP method, %2 = route';
        UnmatchedBodyTok: Label '{"status":"NotFoundError","statusCode":404,"message":"No mock response queued for this request"}', Locked = true;

    procedure Reset()
    begin
        Clear(RouteKeys);
        Clear(StatusCodes);
        Clear(Bodies);
        Clear(Served);
        Clear(RequestCounts);
        UnmatchedRequests := 0;
    end;

    /// <summary>
    /// Queues a fixture, as captured, as the next answer to Method and Route (the path after /v1, such as /payments/{id}/cancel).
    /// </summary>
    procedure Enqueue(Method: HttpRequestType; Route: Text; FixtureName: Text)
    var
        Body: JsonObject;
        StatusCode: Integer;
    begin
        ReadFixture(FixtureName, StatusCode, Body);
        Add(Method, Route, StatusCode, Body);
    end;

    /// <summary>
    /// Queues a payment fixture with its id, orderId, amount and status replaced, so the response matches the row under test.
    /// The payment page URL in nextAction gets the new id too.
    /// </summary>
    procedure EnqueuePayment(Method: HttpRequestType; Route: Text; FixtureName: Text; PaymentId: Text; OrderId: Text; Amount: Integer; Status: Text)
    var
        Body: JsonObject;
        StatusCode: Integer;
    begin
        ReadPaymentFixture(FixtureName, PaymentId, OrderId, Amount, Status, StatusCode, Body);
        Add(Method, Route, StatusCode, Body);
    end;

    /// <summary>
    /// As EnqueuePayment, for a payment made with a live key: the captured fixtures are all test mode.
    /// </summary>
    procedure EnqueueLivePayment(Method: HttpRequestType; Route: Text; FixtureName: Text; PaymentId: Text; OrderId: Text; Amount: Integer; Status: Text)
    var
        Body: JsonObject;
        StatusCode: Integer;
    begin
        ReadPaymentFixture(FixtureName, PaymentId, OrderId, Amount, Status, StatusCode, Body);
        Body.Replace('livemode', true);
        Add(Method, Route, StatusCode, Body);
    end;

    /// <summary>
    /// As EnqueuePayment, with the currency replaced too.
    /// </summary>
    procedure EnqueuePaymentInCurrency(Method: HttpRequestType; Route: Text; FixtureName: Text; PaymentId: Text; OrderId: Text; Amount: Integer; Status: Text; Currency: Text)
    var
        Body: JsonObject;
        StatusCode: Integer;
    begin
        ReadPaymentFixture(FixtureName, PaymentId, OrderId, Amount, Status, StatusCode, Body);
        Body.Replace('currency', Currency);
        Add(Method, Route, StatusCode, Body);
    end;

    local procedure ReadPaymentFixture(FixtureName: Text; PaymentId: Text; OrderId: Text; Amount: Integer; Status: Text; var StatusCode: Integer; var Body: JsonObject)
    var
        NextAction: JsonObject;
        Token: JsonToken;
        CapturedId: Text;
    begin
        ReadFixture(FixtureName, StatusCode, Body);
        Body.Get('id', Token);
        CapturedId := Token.AsValue().AsText();
        Body.Replace('id', PaymentId);
        Body.Replace('orderId', OrderId);
        Body.Replace('amount', Amount);
        Body.Replace('status', Status);
        if Body.Get('nextAction', Token) then begin
            NextAction := Token.AsObject();
            NextAction.Get('redirectUrl', Token);
            NextAction.Replace('redirectUrl', Token.AsValue().AsText().Replace(CapturedId, PaymentId));
            Body.Replace('nextAction', NextAction);
        end;
    end;

    /// <summary>
    /// Answers with the first queued response for the request's method and route. A request with nothing queued
    /// gets a 404 and is counted as unmatched, never raised, so an error the app swallows cannot hide an extra call.
    /// </summary>
    procedure HandleRequest(Request: TestHttpRequestMessage; var Response: TestHttpResponseMessage): Boolean
    var
        RouteKey: Text;
        Index: Integer;
    begin
        RouteKey := GetRouteKey(Request.RequestType(), GetRoute(Request.Path()));
        if RequestCounts.ContainsKey(RouteKey) then
            RequestCounts.Set(RouteKey, RequestCounts.Get(RouteKey) + 1)
        else
            RequestCounts.Add(RouteKey, 1);

        for Index := 1 to RouteKeys.Count() do
            if (RouteKeys.Get(Index) = RouteKey) and not Served.Get(Index) then begin
                Served.Set(Index, true);
                Response.HttpStatusCode := StatusCodes.Get(Index);
                Response.Content.WriteFrom(Bodies.Get(Index));
                exit(false);
            end;

        UnmatchedRequests += 1;
        Response.HttpStatusCode := 404;
        Response.Content.WriteFrom(UnmatchedBodyTok);
        exit(false);
    end;

    procedure RequestCount(Method: HttpRequestType; Route: Text): Integer
    var
        RouteKey: Text;
    begin
        RouteKey := GetRouteKey(Method, Route);
        if RequestCounts.ContainsKey(RouteKey) then
            exit(RequestCounts.Get(RouteKey));
        exit(0);
    end;

    procedure UnmatchedCount(): Integer
    begin
        exit(UnmatchedRequests);
    end;

    local procedure Add(Method: HttpRequestType; Route: Text; StatusCode: Integer; Body: JsonObject)
    var
        BodyText: Text;
    begin
        Body.WriteTo(BodyText);
        RouteKeys.Add(GetRouteKey(Method, Route));
        StatusCodes.Add(StatusCode);
        Bodies.Add(BodyText);
        Served.Add(false);
    end;

    // A fixture file is {"source": {...}, "status": <HTTP status>, "body": <response JSON>}.
    local procedure ReadFixture(FixtureName: Text; var StatusCode: Integer; var Body: JsonObject)
    var
        Fixture: JsonObject;
        Token: JsonToken;
    begin
        Fixture.ReadFrom(NavApp.GetResourceAsText(FixtureName + '.json', TextEncoding::UTF8));
        Fixture.Get('status', Token);
        StatusCode := Token.AsValue().AsInteger();
        Fixture.Get('body', Token);
        Body := Token.AsObject();
    end;

    local procedure GetRoute(Path: Text): Text
    begin
        if Path.StartsWith(BaseUrlTok) then
            exit(Path.Substring(StrLen(BaseUrlTok) + 1));
        exit(Path);
    end;

    local procedure GetRouteKey(Method: HttpRequestType; Route: Text): Text
    begin
        exit(StrSubstNo(RouteKeyTok, Format(Method), Route));
    end;
}
