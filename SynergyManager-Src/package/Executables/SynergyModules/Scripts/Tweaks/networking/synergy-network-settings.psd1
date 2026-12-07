@{
    Name        = 'Apply Synergy Network Settings'
    Description = 'Applies the Synergy network adapter defaults through the DefaultSynergyNetwork toggle. It turns off adapter power-saving features such as Green Ethernet and DMA coalescing for steadier latency, which slightly raises idle power use on laptops.'
    Toggle      = @(
        @{ Name = 'DefaultSynergyNetwork'; State = 'Enable' }
    )
}
