# Pode-instellingen. BodySize = maximum voor een volledige upload (bytes); WebLogic begrenst daarnaast elk bestand.
@{
    Server = @{
        Request = @{
            BodySize = 6291456
            Timeout  = 30
        }
    }
}
