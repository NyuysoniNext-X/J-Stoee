import { createClient } from 'jsr:@supabase/supabase-js@2';

Deno.serve(async (req) => {
  try {
    const supabaseClient = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      {
        auth: {
          autoRefreshToken: false,
          persistSession: false
        }
      }
    );

    // Find deliveries unassigned for 30+ minutes where seller hasn't confirmed
    const thirtyMinutesAgo = new Date(Date.now() - 30 * 60 * 1000).toISOString();
    
    const { data: delayedDeliveries, error: fetchError } = await supabaseClient
      .from('deliveries')
      .select(`
        id,
        order_id,
        orders!inner(
          id,
          order_groups!inner(shipping_city),
          seller_stores!inner(store_city, store_address)
        )
      `)
      .eq('status', 'unassigned')
      .is('seller_ready_at', null)
      .lt('created_at', thirtyMinutesAgo);

    if (fetchError) throw fetchError;

    // Also find deliveries where seller confirmed but no agent claimed after 30 min
    const { data: unclaimedDeliveries, error: unclaimedError } = await supabaseClient
      .from('deliveries')
      .select(`
        id,
        order_id,
        orders!inner(
          id,
          order_groups!inner(shipping_city),
          seller_stores!inner(store_city, store_address)
        )
      `)
      .eq('status', 'unassigned')
      .not('seller_ready_at', 'is', null)
      .lt('seller_ready_at', thirtyMinutesAgo)
      .is('delivery_personnel_id', null);

    if (unclaimedError) throw unclaimedError;

    const allDeliveries = [...(delayedDeliveries || []), ...(unclaimedDeliveries || [])];
    let assignedCount = 0;
    let failedCount = 0;

    for (const delivery of allDeliveries) {
      const city = delivery.orders.order_groups.shipping_city || delivery.orders.seller_stores.store_city;
      const pickupAddress = delivery.orders.seller_stores.store_address || delivery.orders.seller_stores.store_city;

      // Call auto_assign_courier RPC
      const { data: assignedCourier, error: assignError } = await supabaseClient.rpc('auto_assign_courier', {
        p_order_id: delivery.order_id,
        p_city: city
      });

      if (assignError || !assignedCourier) {
        failedCount++;
        // Notify admins that auto-assignment failed
        const { data: adminUser } = await supabaseClient
          .from('user_roles')
          .select('user_id')
          .in('role', ['admin', 'super_admin'])
          .limit(1)
          .single();
        
        if (adminUser) {
          await supabaseClient
            .from('notifications')
            .insert({
              user_id: adminUser.user_id,
              title: 'Auto-assignment failed',
              body: `Delivery for order ${delivery.order_id} could not be assigned — no available agents in ${city}.`,
              link: '/admin/deliveries'
            });
        }
        continue;
      }

      // Set pickup address to seller store location
      await supabaseClient
        .from('deliveries')
        .update({ pickup_address: pickupAddress })
        .eq('id', delivery.id);

      assignedCount++;
    }

    return new Response(
      JSON.stringify({ 
        success: true, 
        assigned: assignedCount, 
        failed: failedCount,
        total: allDeliveries.length
      }),
      { 
        headers: { 'Content-Type': 'application/json' },
        status: 200
      }
    );

  } catch (error) {
    return new Response(
      JSON.stringify({ 
        success: false, 
        error: error.message 
      }),
      { 
        headers: { 'Content-Type': 'application/json' },
        status: 500
      }
    );
  }
});
